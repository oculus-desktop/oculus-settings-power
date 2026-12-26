/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

private const string KEY = "HandleLidSwitch";

private string make_root () {
    try {
        return DirUtils.make_tmp ("logind-config-XXXXXX");
    } catch (Error e) {
        error (e.message);
    }
}

private void write_file (string root, string path, string contents) {
    var full_path = Path.build_filename (root, path);
    DirUtils.create_with_parents (Path.get_dirname (full_path), 0755);
    try {
        FileUtils.set_contents (full_path, contents);
    } catch (Error e) {
        error (e.message);
    }
}

private string? get_value (LoginDHelper.LogindConfig config) {
    try {
        return config.get_value (KEY);
    } catch (Error e) {
        error (e.message);
    }
}

private void set_value (LoginDHelper.LogindConfig config, string key, string value) {
    try {
        config.set_value (key, value);
    } catch (Error e) {
        error (e.message);
    }
}

private void remove_tree (string path) {
    try {
        var dir = Dir.open (path);
        string? name;
        while ((name = dir.read_name ()) != null) {
            var child = Path.build_filename (path, name);
            if (FileUtils.test (child, FileTest.IS_DIR)) {
                remove_tree (child);
            } else {
                assert_cmpint (FileUtils.unlink (child), CompareOperator.EQ, 0);
            }
        }
    } catch (FileError e) {
        error (e.message);
    }
    assert_cmpint (DirUtils.remove (path), CompareOperator.EQ, 0);
}

/* A made-up system root of its own for each case, and the configuration read from it */
private class ConfigCase {
    private ConfigTest body;
    private string root;
    private LoginDHelper.LogindConfig config;

    public ConfigCase (ConfigTest body) {
        this.body = body;
    }

    public void set_up (void* fixture) {
        root = make_root ();
        config = new LoginDHelper.LogindConfig (root);
    }

    public void run (void* fixture) {
        body (root, config);
    }

    public void tear_down (void* fixture) {
        config = null;
        remove_tree (root);
    }
}

[CCode (has_target = false)]
private delegate void ConfigTest (string root, LoginDHelper.LogindConfig config);

private void vendor_file_only (string root, LoginDHelper.LogindConfig config) {
    assert_false (config.present);

    write_file (root, "usr/lib/systemd/logind.conf", "[Login]\n#HandleLidSwitch=suspend\n");
    assert_true (config.present);
    assert_null (get_value (config));

    set_value (config, KEY, "lock");
    assert_cmpstr (get_value (config), CompareOperator.EQ, "lock");
    assert_false (FileUtils.test (Path.build_filename (root, "etc/systemd/logind.conf"), FileTest.EXISTS));
}

private void precedence (string root, LoginDHelper.LogindConfig config) {
    write_file (root, "usr/lib/systemd/logind.conf", "[Login]\nHandleLidSwitch=halt\n");
    write_file (root, "etc/systemd/logind.conf", "; comment\n[Login]\nHandleLidSwitch = poweroff\n");
    assert_cmpstr (get_value (config), CompareOperator.EQ, "poweroff");

    write_file (root, "usr/lib/systemd/logind.conf.d/50-a.conf", "[Login]\nHandleLidSwitch=halt\n");
    assert_cmpstr (get_value (config), CompareOperator.EQ, "halt");

    // Same name in /etc hides the vendor drop-in
    write_file (root, "etc/systemd/logind.conf.d/50-a.conf", "[Other]\nHandleLidSwitch=lock\n");
    assert_cmpstr (get_value (config), CompareOperator.EQ, "poweroff");

    set_value (config, KEY, "ignore");
    set_value (config, "HandleLidSwitchDocked", "suspend");
    assert_cmpstr (get_value (config), CompareOperator.EQ, "ignore");
}

public int main (string[] args) {
    Test.init (ref args);

    var suite = new TestSuite ("logind-config");
    var vendor = new ConfigCase (vendor_file_only);
    suite.add (new TestCase ("vendor-file-only", vendor.set_up, vendor.run, vendor.tear_down));
    var order = new ConfigCase (precedence);
    suite.add (new TestCase ("precedence", order.set_up, order.run, order.tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);

    return Test.run ();
}
