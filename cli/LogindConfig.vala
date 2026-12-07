/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * The logind configuration as systemd-logind sees it: a main file, usually only
 * shipped in /usr/lib, overridden by drop-in files. Changes are written to our
 * own drop-in in /etc so the other files are never touched.
 */
public class LoginDHelper.LogindConfig : Object {
    private const string GROUP = "Login";
    private const string DROP_IN = "etc/systemd/logind.conf.d/90-oculus-power.conf";
    // Highest priority first
    private const string[] CONFIG_DIRS = { "etc/systemd", "run/systemd", "usr/local/lib/systemd", "usr/lib/systemd" };

    public string root { get; construct; }

    public string drop_in_path {
        owned get {
            return Path.build_filename (root, DROP_IN);
        }
    }

    public LogindConfig (string root = "/") {
        Object (root: root);
    }

    /* Whether logind ships a configuration on this system */
    public bool present {
        get {
            return find_main_file () != null;
        }
    }

    /* Returns the value in effect for @key, or null when logind uses its built-in default */
    public string? get_value (string key) throws Error {
        string? value = null;

        var main_file = find_main_file ();
        if (main_file != null) {
            read_value (main_file, key, ref value);
        }

        foreach (unowned var path in find_drop_ins ()) {
            read_value (path, key, ref value);
        }

        return value;
    }

    public void set_value (string key, string value) throws Error {
        var path = drop_in_path;
        var file = new KeyFile ();
        if (FileUtils.test (path, FileTest.EXISTS)) {
            file.load_from_file (path, KeyFileFlags.KEEP_COMMENTS);
        }

        file.set_string (GROUP, key, value);

        if (DirUtils.create_with_parents (Path.get_dirname (path), 0755) != 0) {
            throw new IOError.FAILED ("Could not create %s: %s", Path.get_dirname (path), strerror (errno));
        }

        file.save_to_file (path);
        // The helper may inherit a restrictive umask
        FileUtils.chmod (path, 0644);
    }

    private string? find_main_file () {
        foreach (unowned var dir in CONFIG_DIRS) {
            var path = Path.build_filename (root, dir, "logind.conf");
            if (FileUtils.test (path, FileTest.EXISTS)) {
                return path;
            }
        }

        return null;
    }

    /* Drop-ins in the order they apply. A file name in a higher priority directory hides the same name below it. */
    private List<string> find_drop_ins () {
        var by_name = new HashTable<string, string> (str_hash, str_equal);

        foreach (unowned var dir in CONFIG_DIRS) {
            var drop_in_dir = Path.build_filename (root, dir, "logind.conf.d");
            try {
                var entries = Dir.open (drop_in_dir);
                unowned string? name;
                while ((name = entries.read_name ()) != null) {
                    if (name.has_suffix (".conf") && !by_name.contains (name)) {
                        by_name[name] = Path.build_filename (drop_in_dir, name);
                    }
                }
            } catch (FileError e) {
                if (!(e is FileError.NOENT)) {
                    warning (e.message);
                }
            }
        }

        var names = by_name.get_keys ();
        names.sort (strcmp);

        var paths = new List<string> ();
        foreach (unowned var name in names) {
            paths.append (by_name[name]);
        }

        return paths;
    }

    /* Not a KeyFile: systemd also allows ";" comments, which KeyFile rejects */
    private static void read_value (string path, string key, ref string? value) throws Error {
        string contents;
        FileUtils.get_contents (path, out contents);

        var in_group = false;
        foreach (unowned var raw_line in contents.split ("\n")) {
            var line = raw_line.strip ();
            if (line.has_prefix ("[")) {
                in_group = line == "[%s]".printf (GROUP);
                continue;
            }

            if (!in_group || line.has_prefix ("#") || line.has_prefix (";")) {
                continue;
            }

            var parts = line.split ("=", 2);
            if (parts.length == 2 && parts[0].strip () == key) {
                var new_value = parts[1].strip ();
                // An empty assignment resets to the default
                value = new_value == "" ? null : new_value;
            }
        }
    }
}
