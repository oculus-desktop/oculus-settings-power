/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/*
 * The page against a made-up laptop: UPower, power-profiles-daemon, the logind helper and the compositor's
 * brightness service are all answered by this program on a private bus. Settings stay in memory, and every case
 * gets them as they were and a page of its own.
 */

const string BATTERY_PATH = "/org/freedesktop/UPower/devices/battery_BAT0";
const string MOUSE_PATH = "/org/freedesktop/UPower/devices/mouse_0";

GenericArray<string> calls;
Mutex calls_lock;
DBusConnection server;
/* Kept for the whole process and only stopped: disposing of a TestDBus waits half a minute for the shared connections */
TestDBus bus;

Variant dictionary (string[] names, Variant[] values) {
    var builder = new VariantBuilder (VariantType.VARDICT);
    for (var i = 0; i < names.length; i++) {
        builder.add ("{sv}", names[i], values[i]);
    }

    return builder.end ();
}

Variant properties (string path, string iface) {
    if (path == BATTERY_PATH || path == MOUSE_PATH) {
        var battery = path == BATTERY_PATH;
        return dictionary (
            { "Type", "PowerSupply", "Percentage", "Model", "State", "BatteryLevel", "ChargeThresholdSupported",
              "ChargeThresholdEnabled", "ChargeEndThreshold", "IsPresent", "Online" },
            { new Variant.uint32 (battery ? 2 : 5), new Variant.boolean (battery),
              new Variant.double (battery ? 63 : 30), new Variant.string (battery ? "Cell" : "Trackball"),
              new Variant.uint32 (2), new Variant.uint32 (1), new Variant.boolean (battery),
              new Variant.boolean (battery), new Variant.uint32 (battery ? 80 : 0), new Variant.boolean (true),
              new Variant.boolean (false) }
        );
    }

    if (iface == "org.freedesktop.UPower") {
        return dictionary ({ "OnBattery", "LidIsPresent" },
                           { new Variant.boolean (true), new Variant.boolean (true) });
    }

    if (iface == "net.hadess.PowerProfiles") {
        var profiles = new VariantBuilder (new VariantType ("aa{sv}"));
        foreach (unowned var name in new string[] { "power-saver", "balanced" }) {
            profiles.add_value (dictionary ({ "Profile" }, { new Variant.string (name) }));
        }

        return dictionary ({ "Profiles", "ActiveProfile" }, { profiles.end (), new Variant.string ("balanced") });
    }

    if (iface == "io.elementary.logind.helper") {
        return dictionary ({ "Present" }, { new Variant.boolean (true) });
    }

    return dictionary ({}, {});
}

DBusMessage? serve (DBusConnection connection, owned DBusMessage message, bool incoming) {
    if (!incoming || message.get_message_type () != DBusMessageType.METHOD_CALL) {
        return message;
    }

    var reply = new DBusMessage.method_reply (message);
    var body = message.get_body ();
    switch (message.get_member ()) {
        case "GetAll":
            var iface = body.get_child_value (0).get_string ();
            reply.set_body (new Variant.tuple ({ properties (message.get_path (), iface) }));
            break;
        case "EnumerateDevices":
            reply.set_body (new Variant.tuple ({ new Variant.objv ({ BATTERY_PATH, MOUSE_PATH }) }));
            break;
        case "GetKey":
        case "get_key":
            var key = body.get_child_value (0).get_string ();
            reply.set_body (new Variant ("(s)", key == "HandleLidSwitch" ? "lock" : "poweroff"));
            break;
        case "GetNMonitors":
            reply.set_body (new Variant ("(i)", 2));
            break;
        case "GetMonitorName":
            reply.set_body (new Variant ("(s)", body.get_child_value (0).get_int32 () == 0 ? "Panel" : "Desk screen"));
            break;
        case "GetMonitorBrightness":
            reply.set_body (new Variant ("(d)", 0.5));
            break;
        default:
            calls_lock.lock ();
            calls.add ("%s %s".printf (message.get_member (), body == null ? "" : body.print (false)));
            calls_lock.unlock ();
            break;
    }

    try {
        connection.send_message (reply, DBusSendMessageFlags.NONE, null);
    } catch (Error e) {
        warning ("%s", e.message);
    }

    return null;
}

void settle (uint milliseconds = 300) {
    var loop = new MainLoop ();
    Timeout.add (milliseconds, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

void collect (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> found) {
    if (widget.get_type ().is_a (type)) {
        found.add (widget);
    }

    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, found);
    }
}

GenericArray<Gtk.Widget> all (Gtk.Widget root, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (root, type, found);
    return found;
}

bool says (Gtk.Widget root, string text) {
    var labels = all (root, typeof (Gtk.Label));
    foreach (var label in labels.data) {
        if (((Gtk.Label) label).label == text) {
            return true;
        }
    }

    return false;
}

Power.MainView view;
GLib.Settings power;

void test_laptop () {
    assert_true (says (view, "Battery Level"));
    assert_true (says (view, "63"));
    assert_true (says (view, "Using battery power"));
    assert_true (says (view, "Stops charging at 80% to help the battery last longer."));
    assert_true (says (view, "Trackball"));
    assert_true (says (view, "30%"));
    assert_true (says (view, "Lid Close Behavior"));
    assert_true (says (view, "Panel"));
    assert_true (says (view, "Desk screen"));
    assert_nonnull (view.stack.get_child_by_name ("battery"));
}

void test_lid_actions () {
    var boxes = all (view, typeof (Power.LidCloseActionComboBox));
    assert_cmpint (boxes.length, CompareOperator.EQ, 2);
    /* Lock with the lid alone, shut down when docked, as the helper says */
    assert_cmpuint (((Gtk.DropDown) boxes[0].get_first_child ()).selected, CompareOperator.EQ, 2);
    assert_cmpuint (((Gtk.DropDown) boxes[1].get_first_child ()).selected, CompareOperator.EQ, 1);
}

/* The timeout drop down that shows `position` in the chosen grid */
Gtk.DropDown dropdown_in (Gtk.Widget root) {
    var boxes = all (root, typeof (Power.TimeoutComboBox));
    var found = all (boxes[0], typeof (Gtk.DropDown));
    return (Gtk.DropDown) found[0];
}

void test_timeouts () {
    var ac = dropdown_in (view.stack.get_child_by_name ("ac"));
    var battery = dropdown_in (view.stack.get_child_by_name ("battery"));
    /* 15 minutes; never on battery, whatever the number says */
    assert_cmpuint (ac.selected, CompareOperator.EQ, 3);
    assert_cmpuint (battery.selected, CompareOperator.EQ, 0);

    ac.selected = 6;
    assert_cmpint (power.get_int ("sleep-inactive-ac-timeout"), CompareOperator.EQ, 3600);
    ac.selected = 0;
    assert_cmpstr (power.get_string ("sleep-inactive-ac-type"), CompareOperator.EQ, "nothing");
    battery.selected = 1;
    assert_cmpint (power.get_int ("sleep-inactive-battery-timeout"), CompareOperator.EQ, 300);
    assert_cmpstr (power.get_string ("sleep-inactive-battery-type"), CompareOperator.EQ, "suspend");

    /* A time in between shows as the next one up */
    power.set_string ("sleep-inactive-ac-type", "suspend");
    power.set_int ("sleep-inactive-ac-timeout", 700);
    settle (100);
    assert_cmpuint (ac.selected, CompareOperator.EQ, 3);
    assert_cmpint (power.get_int ("sleep-inactive-ac-timeout"), CompareOperator.EQ, 700);
}

void test_power_button () {
    var boxes = all (view, typeof (Gtk.DropDown));
    Gtk.DropDown? dropdown = null;
    foreach (var widget in boxes.data) {
        var strings = ((Gtk.DropDown) widget).model as Gtk.StringList;
        if (strings != null && strings.get_string (0) == "Do nothing") {
            dropdown = (Gtk.DropDown) widget;
        }
    }

    assert_nonnull (dropdown);
    assert_cmpuint (dropdown.selected, CompareOperator.EQ, 2);
    dropdown.selected = 1;
    assert_cmpstr (power.get_string ("power-button-action"), CompareOperator.EQ, "suspend");
    power.set_string ("power-button-action", "nothing");
    settle (100);
    assert_cmpuint (dropdown.selected, CompareOperator.EQ, 0);
}

void test_power_modes () {
    var daemon = new GLib.Settings ("io.elementary.settings-daemon.power");
    var buttons = all (view.stack.get_child_by_name ("ac"), typeof (Gtk.CheckButton));
    /* Only the profiles this computer has */
    assert_cmpint (buttons.length, CompareOperator.EQ, 2);
    assert_true (((Gtk.CheckButton) buttons[1]).active);
    ((Gtk.CheckButton) buttons[0]).active = true;
    assert_cmpstr (daemon.get_string ("profile-plugged-in"), CompareOperator.EQ, "power-saver");
}

void test_brightness () {
    var rows = all (view, typeof (Power.ScreenBrightnessRow));
    assert_cmpint (rows.length, CompareOperator.EQ, 2);
    var scales = all (rows[1], typeof (Gtk.Scale));
    var scale = (Gtk.Scale) scales[0];
    assert_cmpfloat (scale.get_value (), CompareOperator.EQ, 0.5);
    calls_lock.lock ();
    calls.remove_range (0, calls.length);
    calls_lock.unlock ();
    scale.set_value (0.8);
    settle (100);
    calls_lock.lock ();
    assert_cmpint (calls.length, CompareOperator.EQ, 1);
    assert_cmpstr (calls[0], CompareOperator.EQ, "SetMonitorBrightness (1, 0.80000000000000004)");
    calls_lock.unlock ();
}

Gtk.Window window;

/* A new page in a window, over settings at their defaults */
class PageCase {
    private TestFunc body;

    public PageCase (owned TestFunc body) {
        this.body = (owned) body;
    }

    public void set_up (void* fixture) {
        foreach (unowned var id in new string[] { "org.gnome.settings-daemon.plugins.power",
                                                 "io.elementary.settings-daemon.power" }) {
            var settings = new GLib.Settings (id);
            foreach (unowned var key in settings.settings_schema.list_keys ()) {
                settings.reset (key);
            }
        }

        calls_lock.lock ();
        calls.remove_range (0, calls.length);
        calls_lock.unlock ();

        power = new GLib.Settings ("org.gnome.settings-daemon.plugins.power");
        view = new Power.MainView ();
        window = new Gtk.Window () { child = view, default_width = 800, default_height = 900 };
        window.present ();
        settle (500);
    }

    public void run (void* fixture) {
        body ();
    }

    public void tear_down (void* fixture) {
        window.destroy ();
        window = null;
        view = null;
        settle (100);
    }
}

GenericArray<PageCase> cases;

void add (TestSuite suite, string name, owned TestFunc body) {
    var page = new PageCase ((owned) body);
    cases.add (page);
    suite.add (new TestCase (name, page.set_up, page.run, page.tear_down));
}

int main (string[] args) {
    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    if (Environment.find_program_in_path ("dbus-daemon") == null) {
        return 77;
    }

    /* Up before GTK starts: the watcher it forks hangs in Mesa's exit handlers otherwise. up () clears the display. */
    var display = Environment.get_variable ("DISPLAY");
    var wayland = Environment.get_variable ("WAYLAND_DISPLAY");
    bus = new TestDBus (TestDBusFlags.NONE);
    bus.up ();
    if (display != null) {
        Environment.set_variable ("DISPLAY", display, true);
    }
    if (wayland != null) {
        Environment.set_variable ("WAYLAND_DISPLAY", wayland, true);
    }

    try {
        var address = bus.get_bus_address ();
        Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", address, true);
        calls = new GenericArray<string> ();
        server = new DBusConnection.for_address_sync (address,
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        server.add_filter (serve);
        foreach (unowned var name in new string[] { "org.freedesktop.UPower", "net.hadess.PowerProfiles",
                "io.elementary.logind.helper", "com.oculusdesktop.gala.BrightnessManager" }) {
            server.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                              new Variant ("(su)", name, 0), null, DBusCallFlags.NONE, -1);
        }
    } catch (Error e) {
        error (e.message);
    }

    if (!Gtk.init_check ()) {
        bus.stop ();
        return 77;
    }

    cases = new GenericArray<PageCase> ();
    var suite = new TestSuite ("power");
    add (suite, "laptop", test_laptop);
    add (suite, "lid", test_lid_actions);
    add (suite, "timeouts", test_timeouts);
    add (suite, "button", test_power_button);
    add (suite, "modes", test_power_modes);
    add (suite, "brightness", test_brightness);
    TestSuite.get_root ().add_suite ((owned) suite);
    var status = Test.run ();

    /* Stopping the bus closes the shared connections, which must not end the process first */
    try {
        Bus.get_sync (BusType.SESSION).exit_on_close = false;
        Bus.get_sync (BusType.SYSTEM).exit_on_close = false;
    } catch (IOError e) {
        error (e.message);
    }
    server.exit_on_close = false;
    bus.stop ();
    return status;
}
