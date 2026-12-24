using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Web.Script.Serialization;

[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]

internal static class CoreDC
{
    private static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    private static readonly string StateDirectory = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "CoreDCSuite");

    private static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        if (args.Length == 0 || args[0] == "--help")
        {
            Console.WriteLine("CoreDC jobs [status|last|history] [--limit N] [--json]");
            Console.WriteLine("CoreDC status [--json]");
            Console.WriteLine("CoreDC version [--json]");
            Console.WriteLine("CoreDC health");
            Console.WriteLine("CoreDC config get [--json]");
            Console.WriteLine("CoreDC config set auto|controller|pinned stable|staging [tag]");
            Console.WriteLine("CoreDC update check [--json]");
            Console.WriteLine("CoreDC update apply [--json]");
            Console.WriteLine("CoreDC setup");
            Console.WriteLine("CoreDC migrate [--from-config PATH]");
            return 0;
        }

        try
        {
            string command = args[0];
            if (command == "verify-msi-signature" && args.Length == 4)
            {
                MsiAuthenticode.Verify(args[1], args[2], args[3]);
                return 0;
            }
            if (command == "config")
                return Configure(args);
            if (command == "update" && (args.Length == 2 || (args.Length == 3 && args[2] == "--json"))
                && args[1] == "check")
                return RunUpdate(false, args.Length == 3);
            if (command == "update" && (args.Length == 2 || (args.Length == 3 && args[2] == "--json"))
                && args[1] == "apply")
                return RunUpdate(true, args.Length == 3);
            if (command == "health" && args.Length == 1)
                return RunHealth();
            if ((command == "setup" || command == "migrate") && args.Length == 1)
            {
                Console.WriteLine(InstallationState.Initialize(StateDirectory, null, command == "migrate"));
                return 0;
            }
            if (command == "migrate" && args.Length == 3 && args[1] == "--from-config")
            {
                Console.WriteLine(InstallationState.Initialize(StateDirectory, args[2], true));
                return 0;
            }
            bool asJson = false;
            int limit = 20;
            string query = "status";
            int firstOption = 1;
            if (command == "jobs" && args.Length > 1 && !args[1].StartsWith("--", StringComparison.Ordinal))
            {
                query = args[1];
                if (query != "status" && query != "last" && query != "history")
                    throw new ArgumentException("Unknown jobs query: " + query);
                firstOption = 2;
            }
            for (int i = firstOption; i < args.Length; i++)
            {
                if (args[i] == "--json")
                    asJson = true;
                else if (command == "jobs" && query != "last" && args[i] == "--limit" && i + 1 < args.Length)
                {
                    if (!int.TryParse(args[++i], NumberStyles.None, CultureInfo.InvariantCulture, out limit)
                        || limit < 1 || limit > 100)
                        throw new ArgumentException("--limit must be an integer from 1 to 100.");
                }
                else
                    throw new ArgumentException("Unknown option: " + args[i]);
            }

            if (command == "jobs")
                return ShowJobs(query, limit, asJson);
            if (command == "status")
                return ShowStatus(asJson);
            if (command == "version")
            {
                var build = (AssemblyInformationalVersionAttribute)Attribute.GetCustomAttribute(
                    typeof(CoreDC).Assembly, typeof(AssemblyInformationalVersionAttribute));
                var package = ReadPackageInfo();
                Console.WriteLine(asJson ? Json.Serialize(new
                {
                    version = build.InformationalVersion,
                    tag = package == null ? null : package.tag,
                    msi_version = package == null ? null : package.msi_version
                }) : build.InformationalVersion);
                return 0;
            }
            throw new ArgumentException("Unknown command: " + command);
        }
        catch (Exception error)
        {
            Console.Error.WriteLine("CoreDC: " + error.Message);
            return 1;
        }
    }

    private static int Configure(string[] args)
    {
        if ((args.Length == 2 || (args.Length == 3 && args[2] == "--json")) && args[1] == "get")
        {
            var settings = UpdateSettings.Load(StateDirectory);
            Console.WriteLine(Json.Serialize(settings));
            return 0;
        }
        if ((args.Length == 4 || args.Length == 5) && args[1] == "set")
        {
            var settings = new UpdateSettings { mode = args[2], channel = args[3], tag = args.Length == 5 ? args[4] : null };
            settings.Save(StateDirectory);
            Console.WriteLine(Json.Serialize(settings));
            return 0;
        }
        throw new ArgumentException("Expected config get or config set MODE CHANNEL [TAG].");
    }

    private static string Setting(Dictionary<string, object> config, string section, string name)
    {
        object entry;
        object value;
        if (config.TryGetValue(section, out entry))
        {
            var group = entry as Dictionary<string, object>;
            if (group != null && group.TryGetValue(name, out value))
                return value as string;
        }
        return null;
    }

    private static string SettingsPath()
    {
        string path = Environment.GetEnvironmentVariable("CORE_DC_CONFIG");
        if (String.IsNullOrEmpty(path))
        {
            path = Path.Combine(StateDirectory, "config", "settings.json");
            if (!File.Exists(path))
            {
                string legacy = InstallationState.LegacySettings;
                path = File.Exists(legacy) ? legacy : Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "config", "settings.json");
            }
        }
        return Path.GetFullPath(path);
    }

    private static PackageInfo ReadPackageInfo()
    {
        string metadata = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "package.json");
        if (!File.Exists(metadata))
            return null;
        var result = Json.Deserialize<PackageInfo>(File.ReadAllText(metadata, Encoding.UTF8));
        if (result == null || String.IsNullOrEmpty(result.tag) ||
            !System.Text.RegularExpressions.Regex.IsMatch(result.msi_version ?? "", @"\A[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}\z"))
            throw new InvalidDataException("Invalid installed MSI metadata.");
        return result;
    }

    private static int RunUpdate(bool apply, bool asJson)
    {
        var installed = ReadPackageInfo();
        if (installed == null)
            throw new IOException("MSI update checks require an MSI installation.");
        var settings = UpdateSettings.Load(StateDirectory);
        settings.Validate();
        if (apply && settings.mode == "controller")
        {
            Console.WriteLine(asJson
                ? Json.Serialize(new { mode = "controller", status = "controller_required" })
                : "This CoreDC installation is updated by its controller.");
            return 0;
        }
        string verifier = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Verify-CoreDCPackage.ps1");
        var command = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"))
        {
            Arguments = "-NoLogo -NoProfile -NonInteractive -File \"" + verifier + "\" -VerifyMsi -InstalledMsiVersion "
                + installed.msi_version + (settings.mode == "pinned" ? " -Tag " + settings.tag : " -LatestChannel " + settings.channel),
            UseShellExecute = false,
            RedirectStandardOutput = !apply
        };
        if (apply)
        {
            using (var current = Process.GetCurrentProcess())
                command.Arguments += " -ApplyVerifiedMsi -UpdateParentId " + current.Id.ToString(CultureInfo.InvariantCulture)
                    + " -UpdateParentStart " + current.StartTime.ToUniversalTime().Ticks.ToString(CultureInfo.InvariantCulture);
            using (Process.Start(command)) { }
            Console.WriteLine(asJson
                ? Json.Serialize(new { status = "queued", logs = Path.Combine(StateDirectory, "logs") })
                : "Update queued. Its result will be recorded in the local CoreDC logs directory.");
            return 0;
        }
        command.Arguments += " -Json";
        using (var process = Process.Start(command))
        {
            string output = process.StandardOutput.ReadToEnd();
            process.WaitForExit();
            if (process.ExitCode != 0)
                return process.ExitCode;
            var candidate = Json.Deserialize<VerifiedPackage>(output);
            var version = Version.Parse(candidate.MsiVersion);
            bool available = version.CompareTo(Version.Parse(installed.msi_version)) > 0;
            if (asJson)
                Console.WriteLine(Json.Serialize(new
                {
                    mode = settings.mode, channel = settings.channel, installed = installed.tag,
                    available = available, tag = candidate.Tag, candidate.Commit
                }));
            else
                Console.WriteLine(available ? "Verified update: " + candidate.Tag : "Installed version is current.");
            return 0;
        }
    }

    private static Dictionary<string, object> LoadSettings()
    {
        return Json.Deserialize<Dictionary<string, object>>(File.ReadAllText(SettingsPath(), Encoding.UTF8));
    }

    private static int RunHealth()
    {
        string configuration = SettingsPath();
        string suite = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "suite");
        string healthScript = Path.Combine(suite, "Ad-Health.ps1");
        if (!File.Exists(healthScript))
            throw new FileNotFoundException("The installed CoreDC health script is missing.");

        string powershell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        var command = new ProcessStartInfo(powershell)
        {
            Arguments = "-NoLogo -NoProfile -NonInteractive -File \"" + healthScript + "\" -ConfigPath \"" + configuration + "\"",
            WorkingDirectory = suite,
            UseShellExecute = false
        };
        using (var process = Process.Start(command))
        {
            process.WaitForExit();
            return process.ExitCode;
        }
    }

    private static int ShowJobs(string query, int limit, bool asJson)
    {
        var settings = LoadSettings();
        string database = Setting(settings, "Integration", "DatabasePath");
        if (String.IsNullOrEmpty(database))
            database = Path.Combine(StateDirectory, "jobs.sqlite3");
        if (!File.Exists(database))
            throw new IOException("No local job database found. Run a configured health job first.");

        var jobs = SqliteJobs.Read(database, query, limit);
        if (asJson)
            Console.WriteLine(Json.Serialize(jobs));
        else
        {
            if (jobs.Count == 0)
                Console.WriteLine("No jobs recorded.");
            foreach (Job job in jobs)
                Console.WriteLine("{0}  {1}  {2}  {3}", job.started_utc, job.job, job.status,
                    job.exit_code.HasValue ? "exit " + job.exit_code.Value : "");
        }
        return 0;
    }

    private static int ShowStatus(bool asJson)
    {
        var settings = LoadSettings();
        string root = Setting(settings, "Environment", "StateRoot");
        string name = Setting(settings, "Health", "HealthLogName");
        if (String.IsNullOrEmpty(name))
            throw new InvalidDataException("No local health file is configured.");
        string path = Path.Combine(String.IsNullOrEmpty(root) ? StateDirectory : root, name);
        var snapshot = Json.Deserialize<Dictionary<string, object>>(File.ReadAllText(path, Encoding.UTF8));
        object schema;
        object updated;
        object status;
        if (!snapshot.TryGetValue("schema", out schema) || !Object.Equals(schema, 1)
            || !snapshot.TryGetValue("updated_utc", out updated) || !snapshot.TryGetValue("status", out status))
            throw new InvalidDataException("Invalid CoreDC health snapshot.");
        if (asJson)
            Console.WriteLine(Json.Serialize(snapshot));
        else
            Console.WriteLine("{0}  {1}", updated, status);
        return 0;
    }
}

internal sealed class PackageInfo
{
    public string tag { get; set; }
    public string msi_version { get; set; }
}

internal sealed class VerifiedPackage
{
    public string Tag { get; set; }
    public string MsiVersion { get; set; }
    public string Commit { get; set; }
}

internal sealed class Job
{
    public string job { get; set; }
    public string status { get; set; }
    public int? exit_code { get; set; }
    public string started_utc { get; set; }
}

internal static class SqliteJobs
{
    private const int SqliteRow = 100;
    private const int SqliteDone = 101;
    private const int SqliteNull = 5;
    private const int OpenReadonly = 1;
    private const string Library = "winsqlite3.dll";

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_open_v2(byte[] file, out IntPtr database, int flags, IntPtr vfs);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_close(IntPtr database);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_busy_timeout(IntPtr database, int milliseconds);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_prepare_v2(IntPtr database, byte[] sql, int size, out IntPtr statement, IntPtr tail);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_bind_int(IntPtr statement, int index, int value);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_step(IntPtr statement);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_finalize(IntPtr statement);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_column_bytes(IntPtr statement, int column);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr sqlite3_column_text(IntPtr statement, int column);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_column_int(IntPtr statement, int column);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_column_type(IntPtr statement, int column);

    private static byte[] Utf8(string text)
    {
        return Encoding.UTF8.GetBytes(text + "\0");
    }

    private static string Text(IntPtr statement, int column)
    {
        IntPtr pointer = sqlite3_column_text(statement, column);
        if (pointer == IntPtr.Zero)
            return null;
        byte[] bytes = new byte[sqlite3_column_bytes(statement, column)];
        Marshal.Copy(pointer, bytes, 0, bytes.Length);
        return Encoding.UTF8.GetString(bytes);
    }

    internal static List<Job> Read(string path, string mode, int limit)
    {
        // Keep the database format shared with the Allgm Windows job store.
        const string select = "SELECT r.job, r.status, r.exit_code, strftime('%Y-%m-%dT%H:%M:%fZ',r.started,'unixepoch') FROM runs r";
        const string order = " ORDER BY r.started DESC, r.source, r.epoch, r.run_id LIMIT ?1";
        const string latestPerJob = " WHERE r.rowid = (SELECT x.rowid FROM runs x WHERE x.job = r.job ORDER BY x.started DESC, x.source, x.epoch, x.run_id LIMIT 1)";
        string query = select + (mode == "status" ? latestPerJob : "") + order;
        IntPtr database = IntPtr.Zero;
        IntPtr statement = IntPtr.Zero;
        try
        {
            if (sqlite3_open_v2(Utf8(Path.GetFullPath(path)), out database, OpenReadonly, IntPtr.Zero) != 0)
                throw new IOException("Could not open the local job database read-only.");
            if (sqlite3_busy_timeout(database, 2000) != 0
                || sqlite3_prepare_v2(database, Utf8(query), -1, out statement, IntPtr.Zero) != 0
                || sqlite3_bind_int(statement, 1, mode == "last" ? 1 : limit) != 0)
                throw new IOException("The local job database could not be queried.");

            var jobs = new List<Job>();
            int result;
            while ((result = sqlite3_step(statement)) == SqliteRow)
            {
                jobs.Add(new Job
                {
                    job = Text(statement, 0),
                    status = Text(statement, 1),
                    exit_code = sqlite3_column_type(statement, 2) == SqliteNull
                        ? (int?)null : sqlite3_column_int(statement, 2),
                    started_utc = Text(statement, 3)
                });
            }
            if (result != SqliteDone)
                throw new IOException("The local job database could not be read.");
            return jobs;
        }
        finally
        {
            if (statement != IntPtr.Zero)
                sqlite3_finalize(statement);
            if (database != IntPtr.Zero)
                sqlite3_close(database);
        }
    }
}
