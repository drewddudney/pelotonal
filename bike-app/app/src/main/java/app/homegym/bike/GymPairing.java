package app.homegym.bike;

import android.app.Activity;
import android.text.InputFilter;
import android.text.InputType;
import android.widget.EditText;
import android.widget.TextView;
import android.widget.Toast;
import java.util.*;
import static app.homegym.bike.Ui.Style;

/** Pairing lives in the rider picker so no rider needs to exist on the bike first. */
final class GymPairing {
    private final Activity activity;
    private final Ui ui;
    private final GymSync sync;
    private final Map<String, String> approved = new LinkedHashMap<>();

    GymPairing(Activity activity, Ui ui) {
        this.activity = activity;
        this.ui = ui;
        sync = GymSync.get(activity);
    }

    void show() {
        if (GymSync.unfinished()) { message("Finish the ride before changing servers"); return; }
        if (sync.paired()) { connected(); return; }
        Ui.Sheet s = ui.sheet("Connect your home server", "Enter its HTTPS address and the eight-digit code it shows for a new bike.");
        EditText url = ui.input("https://gym.example.org");
        url.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        url.setContentDescription("Home server address");
        url.setSingleLine();
        EditText code = ui.input("Pairing code");
        code.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_VARIATION_PASSWORD);
        code.setTypeface(url.getTypeface()); // the password type brings its own
        code.setFilters(new InputFilter[]{new InputFilter.LengthFilter(8)});
        code.setContentDescription("Eight-digit pairing code");
        TextView status = ui.caption("Codes expire after ten minutes.");
        s.body.addView(ui.space(28));
        s.body.addView(url);
        s.body.addView(ui.space(18));
        s.body.addView(code);
        s.body.addView(ui.space(20));
        s.body.addView(status);
        s.action("Cancel", Style.GHOST, null, true).action("Continue", Style.PRIMARY, () -> {
            if (!url.isEnabled()) return;
            String address;
            try { address = GymClient.address(url.getText().toString()); }
            catch (RuntimeException invalid) { url.setError("Enter an HTTPS address"); return; }
            String digits = code.getText().toString();
            if (!digits.matches("[0-9]{8}")) { code.setError("Enter all eight digits"); return; }
            status.setText("Contacting the server…");
            url.setEnabled(false);
            code.setEnabled(false);
            sync.pair(address, digits, (pending, error) -> {
                if (!s.dialog.isShowing() || activity.isDestroyed()) return;
                if (pending == null) {
                    status.setText(error);
                    url.setEnabled(true);
                    code.setEnabled(true);
                    code.setText("");
                } else s.close(() -> confirm(pending));
            });
        }, false).show(740);
    }

    private void confirm(GymSync.Pending pending) {
        RiderProfiles local = Household.profiles();
        boolean first = local.all.isEmpty();
        Ui.Sheet s = ui.sheet("Connect riders", first ?
                "These profiles will share their saved rides and goals with your home server." :
                "New profiles start empty. Link an existing rider to share their saved rides and goals with the server.");
        s.body.addView(ui.space(24));
        for (RiderProfiles.Profile member : pending.directory.members) {
            String linked = approved.get(member.id);
            String slot = member.slot < 0 ? "No Watch assigned" : "Watch " + (member.slot + 1);
            s.body.addView(ui.listRow(member.name, slot, ui.rowValue(linked == null ? "New profile" : local.name(linked)),
                    first ? null : () -> s.close(() -> choose(pending, member))));
        }
        s.action("Cancel", Style.GHOST, null, true).action("Connect", Style.PRIMARY, () -> {
            try {
                sync.accept(pending, approved);
                s.dialog.dismiss();
                message("Home server connected");
            } catch (IllegalArgumentException e) { message(e.getMessage()); }
        }, false).show(820);
    }

    private void choose(GymSync.Pending pending, RiderProfiles.Profile member) {
        Ui.Sheet s = ui.sheet("Rides for " + member.name, "Choose whose existing history to share, or start fresh.");
        s.body.addView(ui.space(24));
        s.body.addView(ui.listRow("New profile", "Keep existing bike rides private", null, () -> {
            approved.remove(member.id);
            s.close(() -> confirm(pending));
        }));
        for (RiderProfiles.Profile local : Household.profiles().all.values()) {
            if (approved.containsValue(local.id) && !local.id.equals(approved.get(member.id))) continue;
            s.body.addView(ui.listRow(local.name, "Share saved rides with " + member.name, null, () -> {
                approved.put(member.id, local.id);
                s.close(() -> confirm(pending));
            }));
        }
        s.action("Back", Style.GHOST, () -> confirm(pending), true).show(740);
    }

    private void connected() {
        Ui.Sheet s = ui.sheet("Home server", sync.address());
        TextView detail = ui.caption(sync.status());
        s.body.addView(ui.space(20));
        s.body.addView(detail);
        for (String id : Household.profiles().gym.values()) {
            RiderProfiles.Profile p = Household.profiles().all.get(id);
            s.body.addView(ui.listRow(p.name, p.slot < 0 ? "No Watch assigned" : "Watch " + (p.slot + 1), null, null));
        }
        Runnable refresh = new Runnable() {
            @Override public void run() {
                if (!s.dialog.isShowing()) return;
                if (!sync.paired()) { s.dialog.dismiss(); message(sync.status()); return; }
                detail.setText(sync.status());
                detail.postDelayed(this, 1000);
            }
        };
        s.leading("Disconnect", Style.DANGER, this::disconnect)
                .action("Sync now", Style.GHOST, () -> { sync.request(); detail.setText("Sync requested"); }, false)
                .action("Done", Style.PRIMARY, null, true).show(800);
        refresh.run();
    }

    private void disconnect() {
        ui.sheet("Disconnect the home server?", "Your rides stay on this bike. Server uploads and Watch assignments stop. You can revoke the bike in your server’s access list.")
                .action("Cancel", Style.GHOST, null, true)
                .action("Disconnect", Style.DANGER, () -> {
                    try { sync.disconnect(); }
                    catch (IllegalArgumentException e) { message(e.getMessage()); }
                }, true).show(720);
    }

    private void message(String text) { Toast.makeText(activity, text, Toast.LENGTH_LONG).show(); }
}
