package idedroid;

import android.app.WallpaperColors;
import android.app.WallpaperManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import android.os.Build;
import android.os.Looper;

import java.io.BufferedOutputStream;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FileDescriptor;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Dijalankan sementara lewat app_process sebagai user shell; tidak dipasang di Android dan menghapus dirinya sendiri.
 *
 * Keluaran (big-endian): "IDD1", lalu rekaman {u8 tipe, u32 panjang, isi}:
 *   'T' i32 modeGelap, i32 jumlah, i32 warnaARGB...        warna wallpaper
 *   'A' i64 waktuUpdate, u8 sistem, utf paket, utf nama    satu aplikasi
 *   'E'                                                    akhir daftar
 *   'I' utf paket, u8 adaptif, byte PNG...                 ikon, dijawab untuk tiap baris paket di stdin
 * Berhenti saat stdin berakhir atau menerima baris kosong.
 */
public final class Helper {
    private static final int ICON = 168;

    public static void main(String[] args) throws Exception {
        // Simpan stdout asli; pustaka sistem kadang mencetak ke System.out dan akan merusak protokol.
        DataOutputStream out = new DataOutputStream(new BufferedOutputStream(new FileOutputStream(FileDescriptor.out), 1 << 16));
        System.setOut(System.err);
        if (args.length > 0) new File(args[0]).delete();

        Looper.prepareMainLooper();
        Class<?> at = Class.forName("android.app.ActivityThread");
        Object thread = at.getMethod("systemMain").invoke(null);
        Context ctx = (Context) at.getMethod("getSystemContext").invoke(thread);
        PackageManager pm = ctx.getPackageManager();

        out.writeBytes("IDD1");
        writeTheme(ctx, out);
        writeApps(pm, out);
        record(out, 'E', new byte[0]);
        out.flush();

        BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String pkg;
        while ((pkg = in.readLine()) != null && !pkg.isEmpty()) {
            try {
                record(out, 'I', icon(pm, pkg));
            } catch (Throwable t) {
                ByteArrayOutputStream b = new ByteArrayOutputStream();
                DataOutputStream d = new DataOutputStream(b);
                d.writeUTF(pkg);
                d.writeByte(0);
                record(out, 'I', b.toByteArray());  // PNG kosong: iPhone memakai ikon huruf
            }
            if (!in.ready()) out.flush();
        }
        out.flush();
        System.exit(0);
    }

    private static void record(DataOutputStream out, char type, byte[] body) throws Exception {
        out.writeByte(type);
        out.writeInt(body.length);
        out.write(body);
    }

    private static void writeTheme(Context ctx, DataOutputStream out) throws Exception {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        DataOutputStream d = new DataOutputStream(b);
        int night = ctx.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
        d.writeInt(night == Configuration.UI_MODE_NIGHT_YES ? 1 : 0);
        int[] c = new int[0];
        try {
            if (Build.VERSION.SDK_INT >= 27) {
                WallpaperColors w = WallpaperManager.getInstance(ctx).getWallpaperColors(WallpaperManager.FLAG_SYSTEM);
                if (w != null) {
                    int p = w.getPrimaryColor().toArgb();
                    int s = w.getSecondaryColor() != null ? w.getSecondaryColor().toArgb() : p;
                    int t = w.getTertiaryColor() != null ? w.getTertiaryColor().toArgb() : s;
                    c = new int[] {p, s, t};
                }
            }
        } catch (Throwable t) {
            System.err.println("wallpaper: " + t);
        }
        d.writeInt(c.length);
        for (int x : c) d.writeInt(x);
        record(out, 'T', b.toByteArray());
    }

    private static void writeApps(PackageManager pm, DataOutputStream out) throws Exception {
        Set<String> seen = new HashSet<>();
        for (String cat : new String[] {Intent.CATEGORY_LAUNCHER, Intent.CATEGORY_LEANBACK_LAUNCHER}) {
            List<ResolveInfo> l = pm.queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(cat), 0);
            for (ResolveInfo r : l) {
                String pkg = r.activityInfo.packageName;
                if (!seen.add(pkg)) continue;
                try {
                    ByteArrayOutputStream b = new ByteArrayOutputStream();
                    DataOutputStream d = new DataOutputStream(b);
                    d.writeLong(pm.getPackageInfo(pkg, 0).lastUpdateTime);
                    d.writeByte((r.activityInfo.applicationInfo.flags & ApplicationInfo.FLAG_SYSTEM) != 0 ? 1 : 0);
                    d.writeUTF(pkg);
                    d.writeUTF(String.valueOf(r.loadLabel(pm)));
                    record(out, 'A', b.toByteArray());
                } catch (Throwable t) {
                    System.err.println(pkg + ": " + t);
                }
            }
        }
    }

    private static byte[] icon(PackageManager pm, String pkg) throws Exception {
        Drawable dr = pm.getApplicationIcon(pkg);
        Bitmap bmp = Bitmap.createBitmap(ICON, ICON, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);
        boolean adaptive = Build.VERSION.SDK_INT >= 26 && dr instanceof AdaptiveIconDrawable;
        if (adaptive) {
            // Gambar tanpa mask agar bentuk ikon bisa dipilih di iPhone. Lapisan 108dp, area terlihat 72dp.
            AdaptiveIconDrawable a = (AdaptiveIconDrawable) dr;
            int pad = ICON / 4;
            for (Drawable layer : new Drawable[] {a.getBackground(), a.getForeground()}) {
                if (layer == null) continue;
                layer.setBounds(-pad, -pad, ICON + pad, ICON + pad);
                layer.draw(c);
            }
        } else {
            dr.setBounds(0, 0, ICON, ICON);
            dr.draw(c);
        }
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        DataOutputStream d = new DataOutputStream(b);
        d.writeUTF(pkg);
        d.writeByte(adaptive ? 1 : 0);
        bmp.compress(Bitmap.CompressFormat.PNG, 100, d);
        bmp.recycle();
        return b.toByteArray();
    }
}
