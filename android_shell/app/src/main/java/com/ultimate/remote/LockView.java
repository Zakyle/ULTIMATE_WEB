package com.ultimate.remote;

import android.animation.ObjectAnimator;
import android.annotation.SuppressLint;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.GridLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.function.Consumer;

/** 锁屏和设置锁屏码的界面：盖住整个 App，数字键盘自己画，不弹输入法。 */
@SuppressLint("ViewConstructor")
final class LockView extends FrameLayout {
    /** 解锁 / 设新的 / 核对后再设新的 / 核对后关掉 */
    static final int UNLOCK = 0;
    static final int SET = 1;
    static final int CHANGE = 2;
    static final int DISABLE = 3;

    interface Host {
        /** 在后台核对，结果在界面线程给 */
        void check(String pin, Consumer<Boolean> result);

        int waitSeconds();

        /** 验证通过（解锁、关掉）；设新的时 pin 是新锁屏码，否则为 null */
        void done(String pin);

        /** 不设了 */
        void cancel();

        /** 用指纹 */
        void biometric();
    }

    private static final int CHECK = 0;
    private static final int NEW = 1;
    private static final int AGAIN = 2;

    private final int mode;
    private final Host host;
    private final boolean canBiometric;
    private boolean dark;
    private int length;
    private int step;
    private boolean busy;
    private boolean error;
    private String first = "";
    private String message = "";
    private final StringBuilder code = new StringBuilder();

    private LinearLayout panel;
    private LinearLayout head;
    private LinearLayout dots;
    private TextView title;
    private TextView hint;
    private TextView lengthLink;
    private GridLayout pad;
    private int keySize;
    private boolean wide;

    LockView(Context context, int mode, int length, boolean dark, boolean canBiometric, Host host) {
        super(context);
        this.mode = mode;
        this.host = host;
        this.length = length;
        this.dark = dark;
        this.canBiometric = canBiometric && mode == UNLOCK;
        step = mode == SET ? NEW : CHECK;
        setClickable(true);
        setFocusable(true);
        setFocusableInTouchMode(true);
        build();
        tick();
    }

    int mode() {
        return mode;
    }

    void setDark(boolean on) {
        if (dark == on) return;
        dark = on;
        build();
    }

    // ---------------------------------------------------------------- 界面

    private int text() {
        return dark ? 0xFFF2F2F5 : 0xFF16171B;
    }

    private int text2() {
        return dark ? 0xFFA3A6AE : 0xFF6A6F7A;
    }

    private int accent() {
        return dark ? 0xFF8F8CFF : 0xFF5B57E6;
    }

    private int dp(float value) {
        return Ui.dp(getContext(), value);
    }

    private void build() {
        removeAllViews();
        Context c = getContext();
        setBackgroundColor(dark ? Color.rgb(0x11, 0x11, 0x14) : Color.rgb(0xF5, 0xF5, 0xF7));

        panel = new LinearLayout(c);
        panel.setGravity(Gravity.CENTER);
        head = new LinearLayout(c);
        head.setOrientation(LinearLayout.VERTICAL);
        head.setGravity(Gravity.CENTER_HORIZONTAL);

        ImageView icon = new ImageView(c);
        icon.setImageResource(R.drawable.ic_lock);
        icon.setImageTintList(ColorStateList.valueOf(accent()));
        icon.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        head.addView(icon, new LinearLayout.LayoutParams(dp(34), dp(34)));

        title = Ui.text(c, "", 20, text(), true);
        title.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams titleLp = Ui.wrap();
        titleLp.topMargin = dp(12);
        head.addView(title, titleLp);

        dots = new LinearLayout(c);
        LinearLayout.LayoutParams dotsLp = Ui.wrap();
        dotsLp.topMargin = dp(20);
        head.addView(dots, dotsLp);

        hint = Ui.text(c, "", 14, text2(), false);
        hint.setSingleLine(false);
        hint.setGravity(Gravity.CENTER);
        hint.setMinHeight(dp(40));
        hint.setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
        LinearLayout.LayoutParams hintLp = new LinearLayout.LayoutParams(dp(260), ViewGroup.LayoutParams.WRAP_CONTENT);
        hintLp.topMargin = dp(10);
        head.addView(hint, hintLp);

        LinearLayout links = new LinearLayout(c);
        links.setGravity(Gravity.CENTER);
        lengthLink = null;
        if (mode == UNLOCK) {
            links.addView(link("忘记锁屏码", v -> say("卸载 App 再重装就没有锁屏码了，之后要重新连接电脑", false)));
        } else {
            lengthLink = link("", v -> {
                length = otherLength();
                code.setLength(0);
                refresh();
            });
            links.addView(lengthLink);
            links.addView(link("取消", v -> host.cancel()));
        }
        head.addView(links, Ui.wrap());

        pad = new GridLayout(c);
        pad.setColumnCount(3);
        for (int n = 1; n <= 9; n++) pad.addView(digit(n));
        if (canBiometric) {
            pad.addView(iconKey(fingerprint(), "用指纹解锁", v -> host.biometric()));
        } else {
            pad.addView(new View(c));
        }
        pad.addView(digit(0));
        pad.addView(iconKey(backspace(), "删除一位", v -> erase()));

        panel.addView(head);
        panel.addView(pad);
        addView(panel, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));
        keySize = 0;
        refresh();
    }

    private TextView link(String label, OnClickListener click) {
        TextView t = Ui.text(getContext(), label, 14, accent(), false);
        t.setGravity(Gravity.CENTER);
        t.setPadding(dp(12), 0, dp(12), 0);
        t.setMinHeight(dp(44));
        t.setOnClickListener(click);
        return t;
    }

    private RippleDrawable circle(boolean filled) {
        GradientDrawable fill = new GradientDrawable();
        fill.setShape(GradientDrawable.OVAL);
        fill.setColor(!filled ? Color.TRANSPARENT : dark ? 0xFF232329 : Color.WHITE);
        GradientDrawable mask = new GradientDrawable();
        mask.setShape(GradientDrawable.OVAL);
        mask.setColor(Color.WHITE);
        return new RippleDrawable(ColorStateList.valueOf(dark ? 0x33FFFFFF : 0x22000000), fill, mask);
    }

    private View digit(int n) {
        TextView key = Ui.text(getContext(), String.valueOf(n), 27, text(), false);
        key.setGravity(Gravity.CENTER);
        key.setBackground(circle(true));
        key.setOnClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY);
            press((char) ('0' + n));
        });
        return key;
    }

    private View iconKey(android.graphics.drawable.Drawable icon, String label, OnClickListener click) {
        ImageButton key = new ImageButton(getContext());
        key.setImageDrawable(icon);
        key.setImageTintList(ColorStateList.valueOf(text2()));
        key.setScaleType(ImageView.ScaleType.CENTER);
        key.setBackground(circle(false));
        key.setContentDescription(label);
        key.setOnClickListener(click);
        return key;
    }

    private android.graphics.drawable.Drawable fingerprint() {
        android.graphics.drawable.Drawable d = getContext().getDrawable(R.drawable.ic_fingerprint);
        return d == null ? null : d.mutate();
    }

    private android.graphics.drawable.Drawable backspace() {
        android.graphics.drawable.Drawable d = getContext().getDrawable(R.drawable.ic_backspace);
        return d == null ? null : d.mutate();
    }

    /** 竖着：上面标题下面键盘；手机横着放不下，改成左右 */
    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        int w = MeasureSpec.getSize(widthSpec);
        int h = MeasureSpec.getSize(heightSpec);
        boolean side = w > h && h < dp(560);
        int room = side ? h - dp(48) : h - dp(290);
        int size = Math.max(dp(44), Math.min(dp(72), room / 4 - dp(12)));
        if (size != keySize || side != wide) {
            keySize = size;
            wide = side;
            panel.setOrientation(side ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
            LinearLayout.LayoutParams padLp = Ui.wrap();
            if (side) padLp.leftMargin = dp(48);
            else padLp.topMargin = dp(12);
            pad.setLayoutParams(padLp);
            for (int i = 0; i < pad.getChildCount(); i++) {
                GridLayout.LayoutParams lp = new GridLayout.LayoutParams();
                lp.width = size;
                lp.height = size;
                lp.setMargins(dp(11), dp(6), dp(11), dp(6));
                pad.getChildAt(i).setLayoutParams(lp);
            }
        }
        super.onMeasure(widthSpec, heightSpec);
    }

    private void refresh() {
        title.setText(step == NEW ? "设置锁屏码" : step == AGAIN ? "再输一次" : mode == UNLOCK ? "输入锁屏码" : "输入现在的锁屏码");
        if (lengthLink != null) {
            lengthLink.setVisibility(step == NEW ? VISIBLE : GONE);
            lengthLink.setText("改用 " + otherLength() + " 位数字");
        }
        dots.removeAllViews();
        for (int i = 0; i < length; i++) {
            View dot = new View(getContext());
            GradientDrawable d = new GradientDrawable();
            d.setShape(GradientDrawable.OVAL);
            if (i < code.length()) d.setColor(accent());
            else d.setStroke(dp(1.5f), text2());
            dot.setBackground(d);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(dp(14), dp(14));
            lp.setMargins(dp(9), 0, dp(9), 0);
            dots.addView(dot, lp);
        }
        dots.setContentDescription("已输入 " + code.length() + " 位，共 " + length + " 位");
        int wait = step == CHECK ? host.waitSeconds() : 0;
        hint.setText(wait > 0 ? "错太多次了，" + (wait >= 60 ? wait / 60 + " 分 " : "") + wait % 60 + " 秒后再试" : message);
        hint.setTextColor(wait > 0 || error ? (dark ? 0xFFFF7B80 : 0xFFD13438) : text2());
        pad.setAlpha(wait > 0 ? 0.45f : 1f);
    }

    void say(String text, boolean isError) {
        message = text;
        error = isError;
        refresh();
    }

    private int otherLength() {
        return length == AppLock.LENGTHS[0] ? AppLock.LENGTHS[1] : AppLock.LENGTHS[0];
    }

    /** 输错太多次的倒计时 */
    private final Runnable tick = this::tick;

    private void tick() {
        removeCallbacks(tick);
        refresh();
        if (step == CHECK && host.waitSeconds() > 0) postDelayed(tick, 500);
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        tick();
    }

    @Override
    protected void onDetachedFromWindow() {
        super.onDetachedFromWindow();
        removeCallbacks(tick);
    }

    // ---------------------------------------------------------------- 输入

    private void press(char digit) {
        if (busy || code.length() >= length || (step == CHECK && host.waitSeconds() > 0)) return;
        if (error) {
            message = "";
            error = false;
        }
        code.append(digit);
        refresh();
        if (code.length() == length) submit(code.toString());
    }

    private void erase() {
        if (busy || code.length() == 0) return;
        code.setLength(code.length() - 1);
        refresh();
    }

    private void next(int value) {
        step = value;
        code.setLength(0);
        refresh();
    }

    private void fail(String text) {
        code.setLength(0);
        say(text, true);
        dots.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
        ObjectAnimator.ofFloat(dots, "translationX", 0, -dp(9), dp(9), -dp(9), dp(9), 0).setDuration(400).start();
    }

    private void submit(String pin) {
        if (step == NEW) {
            first = pin;
            message = "";
            next(AGAIN);
            return;
        }
        if (step == AGAIN) {
            if (pin.equals(first)) {
                busy = true;
                host.done(pin);
            } else {
                next(NEW);
                fail("两次输的不一样，重新设一个");
            }
            return;
        }
        busy = true;
        host.check(pin, ok -> {
            busy = false;
            if (!ok) {
                fail("锁屏码不对");
                tick();
            } else if (mode == CHANGE) {
                message = "";
                next(NEW);
            } else {
                host.done(null);
            }
        });
    }

    /** 外接键盘也能输；返回键和音量键不管 */
    boolean onKey(KeyEvent event) {
        int key = event.getKeyCode();
        int digit = key >= KeyEvent.KEYCODE_0 && key <= KeyEvent.KEYCODE_9 ? key - KeyEvent.KEYCODE_0
                : key >= KeyEvent.KEYCODE_NUMPAD_0 && key <= KeyEvent.KEYCODE_NUMPAD_9 ? key - KeyEvent.KEYCODE_NUMPAD_0 : -1;
        if (digit < 0 && key != KeyEvent.KEYCODE_DEL) return false;
        if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
            if (digit >= 0) press((char) ('0' + digit));
            else erase();
        }
        return true;
    }
}
