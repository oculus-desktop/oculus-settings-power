/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2011-2024 elementary, Inc. (https://elementary.io)
 */

public class Power.PowerManager : Object {
    private const string UPOWER_NAME = "org.freedesktop.UPower";
    private const string UPOWER_PATH = "/org/freedesktop/UPower";

    private static Once<PowerManager> instance;
    public static unowned PowerManager get_default () {
        return instance.once (() => { return new PowerManager (); });
    }

    public ListStore batteries { get; private set; }
    public ListStore devices { get; private set; }

    private Upower? upower;

    construct {
        batteries = new ListStore (typeof (Device));
        devices = new ListStore (typeof (Device));

        try {
            upower = Bus.get_proxy_sync (SYSTEM, UPOWER_NAME, UPOWER_PATH);
            upower.device_added.connect (on_device_added);
            upower.device_removed.connect (on_device_removed);

            try {
                foreach (unowned var path in upower.enumerate_devices ()) {
                    on_device_added (path);
                }
            } catch (Error e) {
                critical ("acpi couldn't get upower devices: %s", e.message);
            }
        } catch (Error e) {
            critical ("Connecting to UPower bus failed: %s", e.message);
        }

        OculusDevices.Client.get_default ().changed.connect (update_accessories);
        update_accessories ();
    }

    /* Batteries of mice and keyboards that only the device service can read */
    private void update_accessories () {
        var found = OculusDevices.Client.get_default ().battery_devices ();
        var known = new GenericSet<string> (str_hash, str_equal);

        for (int i = (int) devices.get_n_items () - 1; i >= 0; i--) {
            var device = (Device) devices.get_item (i);
            if (device.accessory_id == null) {
                continue;
            }

            bool still = false;
            foreach (unowned var info in found) {
                if (info.id == device.accessory_id) {
                    device.update_accessory (info);
                    known.add (info.id);
                    still = true;
                }
            }

            if (!still) {
                devices.remove (i);
            }
        }

        foreach (unowned var info in found) {
            if (!(info.id in known)) {
                devices.append (new Device.accessory (info));
            }
        }
    }

    public bool on_battery () {
        return upower.on_battery;
    }

    public bool has_lid () {
        return upower.lid_is_present;
    }

    private void on_device_added (ObjectPath device_path) {
        var device = new Device (device_path);
        uint position = -1;

        if (device.device_type == LINE_POWER) {
            return;
        }

        /*
        * Need to verify power-supply before considering it a laptop battery.
        * Otherwise it will likely be the battery for a device of an unknown type.
        */
        if (device.device_type == BATTERY && device.power_supply) {
            var found = batteries.find_with_equal_func (device, (EqualFunc<Device>) Device.equal_func, out position);

            if (!found) {
                batteries.append (device);
            }
        } else {
            var found = devices.find_with_equal_func (device, (EqualFunc<Device>) Device.equal_func, out position);

            if (!found) {
                devices.append (device);
            }
        }
    }

    private void on_device_removed (ObjectPath device_path) {
        uint position = -1;

        // Try devices first. More likely to be unplugged than batteries
        var found = devices.find_with_equal_func (new Device (device_path), (EqualFunc<Device>) Device.equal_func,
                                                  out position);
        if (found) {
            devices.remove (position);
            return;
        }

        batteries.find_with_equal_func (new Device (device_path), (EqualFunc<Device>) Device.equal_func, out position);

        if (position != -1) {
            batteries.remove (position);
        }
    }
}
