/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2024 elementary, Inc. (https://elementary.io)
 */

public class Power.BatteryBox : Gtk.Grid {
    construct {
        var battery_header = new Granite.HeaderLabel ("");

        var devices_box = new Gtk.Box (HORIZONTAL, 24) {
            margin_bottom = 6
        };

        var batteries = PowerManager.get_default ().batteries;

        for (int i = 0; i < batteries.n_items; i++) {
            devices_box.append (new Battery ((Device) batteries.get_item (i)));
        }

        battery_header.label = ngettext (
            _("Battery Level"),
            _("Battery Levels"),
            batteries.n_items
        );

        var show_percent_switch = new Gtk.Switch () {
            halign = END,
            valign = CENTER
        };

        var show_percent_label = new Granite.HeaderLabel (_("Show Percentage In Panel")) {
            mnemonic_widget = show_percent_switch,
            size = H4
        };

        Settings wingpanel_power_settings;
        var wingpanel_power_schema = SettingsSchemaSource.get_default ().lookup ("io.elementary.panel.power", true);
        if (wingpanel_power_schema != null) {
            wingpanel_power_settings = new Settings ("io.elementary.panel.power");
        } else {
            wingpanel_power_settings = new Settings ("io.elementary.desktop.wingpanel.power");
        }

        wingpanel_power_settings.bind ("show-percentage", show_percent_switch, "active", DEFAULT);

        Device[] threshold_batteries = {};
        for (int i = 0; i < batteries.n_items; i++) {
            var battery = (Device) batteries.get_item (i);
            if (battery.charge_threshold_supported) {
                threshold_batteries += battery;
            }
        }

        var health_switch = new Gtk.Switch () {
            halign = END,
            valign = CENTER
        };

        var health_label = new Granite.HeaderLabel (_("Preserve Battery Health")) {
            mnemonic_widget = health_switch,
            secondary_text = _("Limits how far the battery charges to help it last longer. It may stop short of 100%."),
            size = H4
        };

        health_label.visible = health_switch.visible = threshold_batteries.length > 0;

        if (threshold_batteries.length > 0) {
            var syncing = false;

            // Reflects every supported battery, so changes made elsewhere (Quick Settings, firmware) show up here
            void sync () {
                var all_enabled = true;
                uint end_threshold = 0;
                foreach (var battery in threshold_batteries) {
                    all_enabled = all_enabled && battery.charge_threshold_enabled;
                    end_threshold = uint.max (end_threshold, battery.charge_end_threshold);
                }

                syncing = true;
                health_switch.active = all_enabled;
                health_switch.state = all_enabled;
                syncing = false;

                // Only promise a number when the hardware gave us one
                if (all_enabled && end_threshold > 0) {
                    health_label.secondary_text = _("Stops charging at %u%% to help the battery last longer.").printf (end_threshold);
                } else {
                    health_label.secondary_text = _("Limits how far the battery charges to help it last longer. It may stop short of 100%.");
                }
            }

            sync ();

            foreach (var battery in threshold_batteries) {
                battery.notify["charge-threshold-enabled"].connect (() => sync ());
                battery.notify["charge-end-threshold"].connect (() => sync ());
            }

            health_switch.state_set.connect ((state) => {
                if (syncing) {
                    return false;
                }

                health_switch.sensitive = false;
                set_threshold.begin (threshold_batteries, state, (obj, res) => {
                    var error = set_threshold.end (res);
                    health_switch.sensitive = true;

                    if (error != null) {
                        warning ("Couldn't change battery health mode: %s", error);
                        sync ();
                        health_label.secondary_text = _("Couldn't change battery health mode.");
                    } else {
                        health_switch.state = state;
                    }
                });

                return true;
            });
        }

        column_spacing = 12;
        row_spacing = 6;
        attach (battery_header, 0, 0, 2);
        attach (devices_box, 0, 1, 2);
        attach (show_percent_label, 0, 3);
        attach (show_percent_switch, 1, 3);
        attach (health_label, 0, 4);
        attach (health_switch, 1, 4);
    }

    // Returns null on success, or the error message
    private async string? set_threshold (Device[] batteries, bool enabled) {
        foreach (var battery in batteries) {
            try {
                yield battery.set_charge_threshold (enabled);
            } catch (Error e) {
                return e.message;
            }
        }

        return null;
    }

    private class Battery : Gtk.Grid {
        public Device device { get; construct; }

        private Gtk.LevelBar charge_levelbar;

        public Battery (Device device) {
            Object (device: device);
        }

        construct {
            var charge_label = new Gtk.Label ("") {
                valign = BASELINE
            };
            charge_label.add_css_class (Granite.STYLE_CLASS_H1_LABEL);

            var cent_label = new Gtk.Label ("%") {
                halign = START,
                hexpand = true,
                valign = BASELINE
            };
            cent_label.add_css_class (Granite.STYLE_CLASS_H3_LABEL);

            charge_levelbar = new Gtk.LevelBar.for_interval (0, 100) {
                hexpand = true
            };
            charge_levelbar.add_offset_value ("full", 100);

            var state_label = new Gtk.Label ("") {
                halign = START
            };
            state_label.add_css_class (Granite.STYLE_CLASS_DIM_LABEL);

            row_spacing = 6;
            attach (charge_label, 0, 0);
            attach (cent_label, 1, 0);
            attach (charge_levelbar, 0, 2, 2);
            attach (state_label, 0, 3, 2);

            device.bind_property ("percentage", charge_levelbar, "value", SYNC_CREATE);

            device.bind_property ("percentage", charge_label, "label", SYNC_CREATE,
                ((binding, srcval, ref targetval) => {
                    targetval.set_string ("%.0f".printf ((double) srcval));
                    return true;
                })
            );

            // With battery health mode on, a battery held below 100% would otherwise read as just "Fully charged"
            // or "Waiting to charge"
            void update_state_label () {
                var at_limit = device.charge_threshold_enabled && device.percentage < 100
                    && (device.state == PENDING_CHARGE || device.state == FULLY_CHARGED);

                state_label.label = at_limit ? _("Charging paused by battery health mode") : device.state.to_string ();
            }

            update_state_label ();
            device.notify["state"].connect (() => update_state_label ());
            device.notify["percentage"].connect (() => update_state_label ());
            device.notify["charge-threshold-enabled"].connect (() => update_state_label ());

            update_levelbar_offsets ();
            device.notify["state"].connect (update_levelbar_offsets);
        }

        private void update_levelbar_offsets () {
            if (device.state == CHARGING || device.state == FULLY_CHARGED) {
                charge_levelbar.remove_offset_value ("high");
                charge_levelbar.remove_offset_value ("middle");
                charge_levelbar.remove_offset_value ("low");
            } else {
                charge_levelbar.add_offset_value ("high", 99);
                charge_levelbar.add_offset_value ("middle", 20);
                charge_levelbar.add_offset_value ("low", 10);
            }
        }
    }
}
