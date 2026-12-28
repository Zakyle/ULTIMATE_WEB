package com.ultimate.remote;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.hardware.biometrics.BiometricManager;
import android.hardware.biometrics.BiometricPrompt;
import android.os.Build;
import android.os.CancellationSignal;
import android.util.Base64;

import org.json.JSONObject;

import java.security.MessageDigest;
import java.security.SecureRandom;

import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;

/**
 * 锁屏码：存在这台设备上（加盐散列，不存明文），卸载 App 就没了。
 * 指纹用系统自带的验证框，App 拿不到指纹，只知道通过没有。
 */
final class AppLock {
    static final int[] LENGTHS = {4, 6};
    private static final int ROUNDS = 60_000;
    private static final int FREE_TRIES = 5;
    private static final int[] WAITS = {30, 60, 300, 900};

    private final Context context;
    private final SharedPreferences prefs;

    AppLock(Context context) {
        this.context = context;
        prefs = context.getSharedPreferences("lock", Context.MODE_PRIVATE);
    }

    boolean enabled() {
        return prefs.contains("hash");
    }

    int length() {
        return prefs.getInt("length", 4);
    }

    /** 离开几分钟后要锁；0 = 一离开就锁 */
    int timeout() {
        return prefs.getInt("timeout", 0);
    }

    void setTimeout(int minutes) {
        prefs.edit().putInt("timeout", Math.max(0, minutes)).apply();
    }

    boolean biometric() {
        return prefs.getBoolean("biometric", true) && canUseBiometric();
    }

    void setBiometric(boolean on) {
        prefs.edit().putBoolean("biometric", on).apply();
    }

    /** 最近任务里不显示画面 */
    boolean hideRecents() {
        return prefs.getBoolean("hideRecents", true);
    }

    void setHideRecents(boolean on) {
        prefs.edit().putBoolean("hideRecents", on).apply();
    }

    /** 通知栏、系统锁屏的播放卡片不写片名和封面 */
    boolean hideMedia() {
        return prefs.getBoolean("hideMedia", true);
    }

    void setHideMedia(boolean on) {
        prefs.edit().putBoolean("hideMedia", on).apply();
    }

    // ---------------------------------------------------------------- 锁屏码（散列要算一会儿，别在界面线程里调）

    boolean save(String pin) {
        byte[] salt = new byte[16];
        new SecureRandom().nextBytes(salt);
        byte[] hash = hash(pin, salt);
        return hash != null && prefs.edit()
                .putString("salt", Base64.encodeToString(salt, Base64.NO_WRAP))
                .putString("hash", Base64.encodeToString(hash, Base64.NO_WRAP))
                .putInt("length", pin.length())
                .remove("fails").remove("until").commit();
    }

    boolean check(String pin) {
        if (waitSeconds() > 0) return false;
        byte[] salt = Base64.decode(prefs.getString("salt", ""), Base64.NO_WRAP);
        byte[] saved = Base64.decode(prefs.getString("hash", ""), Base64.NO_WRAP);
        byte[] hash = hash(pin, salt);
        if (hash != null && saved.length > 0 && MessageDigest.isEqual(hash, saved)) {
            passed();
            return true;
        }
        int fails = prefs.getInt("fails", 0) + 1;
        int wait = fails < FREE_TRIES ? 0 : WAITS[Math.min(fails - FREE_TRIES, WAITS.length - 1)];
        prefs.edit().putInt("fails", fails)
                .putLong("until", wait == 0 ? 0 : System.currentTimeMillis() + wait * 1000L).commit();
        return false;
    }

    /** 验证通过：之前输错的不算了 */
    void passed() {
        prefs.edit().remove("fails").remove("until").apply();
    }

    /** 错太多次，还要等几秒 */
    int waitSeconds() {
        long left = (prefs.getLong("until", 0) - System.currentTimeMillis() + 999) / 1000;
        // 系统时间被往回调过时，最多也只等一轮
        return (int) Math.max(0, Math.min(WAITS[WAITS.length - 1], left));
    }

    void clear() {
        prefs.edit().clear().apply();
    }

    private static byte[] hash(String pin, byte[] salt) {
        try {
            PBEKeySpec spec = new PBEKeySpec(pin.toCharArray(), salt, ROUNDS, 256);
            return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
        } catch (Exception e) {
            return null;
        }
    }

    // ---------------------------------------------------------------- 指纹

    /** 有传感器，而且系统里录过 */
    @SuppressLint("MissingPermission")
    @SuppressWarnings("deprecation")
    boolean canUseBiometric() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                BiometricManager manager = context.getSystemService(BiometricManager.class);
                return manager != null && manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_WEAK)
                        == BiometricManager.BIOMETRIC_SUCCESS;
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                BiometricManager manager = context.getSystemService(BiometricManager.class);
                return manager != null && manager.canAuthenticate() == BiometricManager.BIOMETRIC_SUCCESS;
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                android.hardware.fingerprint.FingerprintManager manager =
                        context.getSystemService(android.hardware.fingerprint.FingerprintManager.class);
                return manager != null && manager.isHardwareDetected() && manager.hasEnrolledFingerprints();
            }
        } catch (Exception ignored) {
        }
        // 安卓 9 以前没有统一的验证框，只用锁屏码
        return false;
    }

    /** 没有指纹、只有人脸的设备叫「生物识别」 */
    String biometricName() {
        if (!canUseBiometric()) return "";
        return context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_FINGERPRINT) ? "指纹" : "生物识别";
    }

    interface Result {
        /** ok 为假时 message 是要显示的话，用户自己取消的为空 */
        void done(boolean ok, String message);
    }

    /** 弹出系统的验证框；返回值用来收起它，弹不出来为 null */
    @SuppressLint("MissingPermission")
    CancellationSignal ask(Activity activity, Result result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !biometric()) return null;
        try {
            CancellationSignal cancel = new CancellationSignal();
            BiometricPrompt.Builder builder = new BiometricPrompt.Builder(activity)
                    .setTitle("解锁 Ultimate")
                    .setNegativeButton("用锁屏码", activity.getMainExecutor(), (dialog, which) -> result.done(false, ""));
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setConfirmationRequired(false);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK);
            }
            builder.build().authenticate(cancel, activity.getMainExecutor(), new BiometricPrompt.AuthenticationCallback() {
                @Override
                public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult r) {
                    result.done(true, "");
                }

                @Override
                public void onAuthenticationError(int code, CharSequence text) {
                    boolean quiet = code == BiometricPrompt.BIOMETRIC_ERROR_CANCELED
                            || code == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED
                            || code == BiometricPrompt.BIOMETRIC_ERROR_TIMEOUT;
                    result.done(false, quiet || text == null ? "" : text.toString());
                }
            });
            return cancel;
        } catch (Exception e) {
            return null;
        }
    }

    /** 给网页的设置页看 */
    String state() {
        try {
            return new JSONObject()
                    .put("enabled", enabled())
                    .put("timeout", timeout())
                    .put("biometric", biometric())
                    .put("biometricName", biometricName())
                    .put("hideRecents", hideRecents())
                    .put("hideMedia", hideMedia())
                    .toString();
        } catch (Exception e) {
            return "{}";
        }
    }
}
