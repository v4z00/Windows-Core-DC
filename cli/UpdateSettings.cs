using System;
using System.IO;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

public sealed class UpdateSettings
{
    public string mode { get; set; }
    public string channel { get; set; }
    public string tag { get; set; }

    private static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    private const string MutexName = @"Global\CoreDC.UpdateSettings";
    private const string StableTag = @"\Av(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z";
    private const string StagingTag = @"\Astaging/v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-test\.[1-9][0-9]*\z";

    public void Validate()
    {
        if (mode != "auto" && mode != "controller" && mode != "pinned")
            throw new InvalidDataException("Update mode must be auto, controller or pinned.");
        if (channel != "stable" && channel != "staging")
            throw new InvalidDataException("Update channel must be stable or staging.");
        if (mode == "pinned")
        {
            if (String.IsNullOrEmpty(tag) || tag.Length > 64 || !Regex.IsMatch(tag, channel == "stable" ? StableTag : StagingTag))
                throw new InvalidDataException("Pinned mode requires an exact tag in the selected channel.");
        }
        else if (!String.IsNullOrEmpty(tag))
            throw new InvalidDataException("A version tag is only valid in pinned mode.");
    }

    internal static UpdateSettings Load(string root)
    {
        string path = Path.Combine(root, "update.json");
        if (!File.Exists(path))
            return new UpdateSettings { mode = "auto", channel = "stable" };
        var attributes = File.GetAttributes(path);
        if ((attributes & FileAttributes.ReparsePoint) != 0)
            throw new IOException("The update settings file must not be a reparse point.");
        var settings = Json.Deserialize<UpdateSettings>(File.ReadAllText(path, Encoding.UTF8));
        if (settings == null)
            throw new InvalidDataException("Missing update settings.");
        settings.Validate();
        return settings;
    }

    internal void Save(string root)
    {
        Validate();
        if (!Directory.Exists(root) || (File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("The installer must create a protected CoreDC state directory first.");
        var directory = new DirectoryInfo(root);
        var parent = directory.Parent;
        if (parent == null || (parent.Attributes & FileAttributes.ReparsePoint) != 0)
            throw new IOException("Invalid CoreDC state directory.");
        InstallationState.AssertPrivateDirectory(root);
        using (var mutex = AcquireLock())
        {
            string path = Path.Combine(root, "update.json");
            string temporary = Path.Combine(root, "update-" + Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                if (File.Exists(path) && (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("The update settings file must not be a reparse point.");
                using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                using (var writer = new StreamWriter(stream, new UTF8Encoding(false)))
                    writer.WriteLine(Json.Serialize(this));
                if (File.Exists(path))
                    File.Replace(temporary, path, null);
                else
                    File.Move(temporary, path);
            }
            finally
            {
                try { File.Delete(temporary); }
                finally { mutex.ReleaseMutex(); }
            }
        }
    }

    internal static Mutex AcquireLock()
    {
        var administrators = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
        var system = new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null);
        var security = new MutexSecurity();
        security.AddAccessRule(new MutexAccessRule(administrators, MutexRights.FullControl, AccessControlType.Allow));
        security.AddAccessRule(new MutexAccessRule(system, MutexRights.FullControl, AccessControlType.Allow));
        bool created;
        var mutex = new Mutex(false, MutexName, out created, security);
        try
        {
            if (mutex.WaitOne(0))
                return mutex;
            throw new IOException("Another CoreDC update or configuration change is running.");
        }
        catch (AbandonedMutexException) { return mutex; }
        catch
        {
            mutex.Dispose();
            throw;
        }
    }
}
