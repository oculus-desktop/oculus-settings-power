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

public int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/logind-config/vendor-file-only", () => {
        var root = make_root ();
        var config = new LoginDHelper.LogindConfig (root);
        assert_false (config.present);

        write_file (root, "usr/lib/systemd/logind.conf", "[Login]\n#HandleLidSwitch=suspend\n");
        assert_true (config.present);
        assert_null (get_value (config));

        set_value (config, KEY, "lock");
        assert_cmpstr (get_value (config), CompareOperator.EQ, "lock");
        assert_false (FileUtils.test (Path.build_filename (root, "etc/systemd/logind.conf"), FileTest.EXISTS));
    });

    Test.add_func ("/logind-config/precedence", () => {
        var root = make_root ();
        var config = new LoginDHelper.LogindConfig (root);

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
    });

    return Test.run ();
}
