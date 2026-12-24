using System;
using System.Collections.Generic;
using System.IO;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

internal static class InstallationState
{
    private static readonly SecurityIdentifier Administrators =
        new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
    private static readonly SecurityIdentifier SystemAccount =
        new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null);

    internal static string LegacySettings
    {
        get { return Path.Combine(Path.GetPathRoot(Environment.SystemDirectory), "CoreDCSuite", "config", "settings.json"); }
    }

    internal static void AssertPrivateDirectory(string path)
    {
        var directory = new DirectoryInfo(path);
        if (!directory.Exists || (directory.Attributes & FileAttributes.ReparsePoint) != 0)
            throw new IOException("CoreDC requires a physical state directory.");
        AssertPrivateAcl(directory.GetAccessControl(AccessControlSections.Access | AccessControlSections.Owner));
    }

    private static void AssertPrivateAcl(FileSystemSecurity acl)
    {
        var owner = (SecurityIdentifier)acl.GetOwner(typeof(SecurityIdentifier));
        if (!IsTrusted(owner))
            throw new IOException("CoreDC state has an unexpected owner.");
        var dangerous = FileSystemRights.Write | FileSystemRights.Delete | FileSystemRights.DeleteSubdirectoriesAndFiles |
            FileSystemRights.ChangePermissions | FileSystemRights.TakeOwnership | (FileSystemRights)0x50000000;
        foreach (FileSystemAccessRule rule in acl.GetAccessRules(true, true, typeof(SecurityIdentifier)))
        {
            if (rule.AccessControlType == AccessControlType.Allow && (rule.FileSystemRights & dangerous) != 0
                && !IsTrusted(rule.IdentityReference) && (rule.PropagationFlags & PropagationFlags.InheritOnly) == 0)
                throw new IOException("CoreDC state can be changed by an untrusted account.");
        }
    }

    private static bool IsTrusted(IdentityReference identity)
    {
        return identity.Equals(Administrators) || identity.Equals(SystemAccount);
    }

    private static void AssertPhysicalPath(string path)
    {
        for (var directory = new DirectoryInfo(path); directory != null; directory = directory.Parent)
            if (directory.Exists && (directory.Attributes & FileAttributes.ReparsePoint) != 0)
                throw new IOException("CoreDC paths must not cross a reparse point.");
    }

    private static void EnsurePrivateDirectory(string path)
    {
        AssertPhysicalPath(path);
        if (!Directory.Exists(path))
        {
            var acl = new DirectorySecurity();
            acl.SetOwner(Administrators);
            acl.SetAccessRuleProtection(true, false);
            var inheritance = InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit;
            foreach (var identity in new[] { Administrators, SystemAccount })
                acl.AddAccessRule(new FileSystemAccessRule(identity, FileSystemRights.FullControl, inheritance,
                    PropagationFlags.None, AccessControlType.Allow));
            Directory.CreateDirectory(path, acl);
        }
        AssertPrivateDirectory(path);
    }

    internal static string Initialize(string root, string source, bool migrate)
    {
        string target = Path.Combine(root, "config", "settings.json");
        EnsurePrivateDirectory(root);
        EnsurePrivateDirectory(Path.GetDirectoryName(target));
        if (File.Exists(target))
        {
            ReadSettings(target, true);
            if (source != null && !String.Equals(Path.GetFullPath(source), target, StringComparison.OrdinalIgnoreCase))
                throw new IOException("Canonical CoreDC configuration already exists. The legacy file was not imported over it.");
            return "existing";
        }

        string input = source;
        bool implicitLegacy = false;
        if (String.IsNullOrEmpty(input))
        {
            if (File.Exists(LegacySettings))
            {
                input = LegacySettings;
                implicitLegacy = true;
                AssertPrivateDirectory(Path.GetDirectoryName(Path.GetDirectoryName(input)));
            }
            else if (migrate)
                throw new IOException("No legacy configuration found. Supply --from-config with its exact path.");
            else
                input = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "suite", "config", "settings.example.json");
        }
        byte[] settings = ReadSettings(input, implicitLegacy);
        string temporary = Path.Combine(Path.GetDirectoryName(target), "settings-" + Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                stream.Write(settings, 0, settings.Length);
            File.Move(temporary, target);
        }
        finally { File.Delete(temporary); }
        return migrate || !input.EndsWith("settings.example.json", StringComparison.OrdinalIgnoreCase) ? "imported" : "initialized";
    }

    internal static string SettingsHash(string root)
    {
        return Hash(ReadSettings(Path.Combine(root, "config", "settings.json"), true));
    }

    internal static bool ReplaceSettings(string root, string source, string expectedHash, out string newHash)
    {
        if (!Regex.IsMatch(expectedHash, @"\A[0-9a-fA-F]{64}\z"))
            throw new ArgumentException("Expected a complete current settings SHA-256.");
        AssertPrivateDirectory(root);
        byte[] replacement = ReadSettings(source, true);
        var settings = ParseSettings(replacement);
        foreach (string required in new[] { "Install", "Cleanup", "Services", "Console", "FolderScan", "Signing", "Integration" })
            if (!settings.ContainsKey(required))
                throw new InvalidDataException("Replacement settings are missing " + required + ".");
        newHash = Hash(replacement);
        string target = Path.Combine(root, "config", "settings.json");
        string temporary = Path.Combine(Path.GetDirectoryName(target), "settings-" + Guid.NewGuid().ToString("N") + ".tmp");
        using (var mutex = UpdateSettings.AcquireLock())
        {
            try
            {
                string current = SettingsHash(root);
                if (!String.Equals(current, expectedHash, StringComparison.OrdinalIgnoreCase))
                    throw new IOException("CoreDC settings changed since they were reviewed.");
                if (current == newHash)
                    return false;
                using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    stream.Write(replacement, 0, replacement.Length);
                File.Replace(temporary, target, null);
                return true;
            }
            finally
            {
                try { File.Delete(temporary); }
                finally { mutex.ReleaseMutex(); }
            }
        }
    }

    private static string Hash(byte[] bytes)
    {
        using (var sha256 = SHA256.Create())
            return BitConverter.ToString(sha256.ComputeHash(bytes)).Replace("-", "");
    }

    private static byte[] ReadSettings(string path, bool requirePrivate)
    {
        string full = Path.GetFullPath(path);
        AssertPhysicalPath(Path.GetDirectoryName(full));
        var input = new FileInfo(full);
        if (!input.Exists || input.Length > 1024 * 1024 || (input.Attributes & FileAttributes.ReparsePoint) != 0)
            throw new IOException("The CoreDC settings file is missing, too large or redirected.");
        if (requirePrivate)
        {
            AssertPrivateDirectory(input.DirectoryName);
            AssertPrivateAcl(input.GetAccessControl(AccessControlSections.Access | AccessControlSections.Owner));
        }
        byte[] bytes = File.ReadAllBytes(full);
        var settings = ParseSettings(bytes);
        object schema;
        if (settings == null || !settings.TryGetValue("SchemaVersion", out schema) || !Object.Equals(schema, 1)
            || !settings.ContainsKey("Environment") || !settings.ContainsKey("Health") || !settings.ContainsKey("Autostart"))
            throw new InvalidDataException("Unsupported or incomplete CoreDC settings file.");
        return bytes;
    }

    private static Dictionary<string, object> ParseSettings(byte[] bytes)
    {
        string text = new UTF8Encoding(false, true).GetString(bytes).TrimStart(new[] { '\uFEFF' });
        return new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(text);
    }
}
