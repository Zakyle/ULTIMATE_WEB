package com.ultimate.remote;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.LruCache;
import android.view.GestureDetector;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.SeekBar;
import android.widget.TextView;

import androidx.annotation.NonNull;
import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;
import androidx.viewpager2.widget.ViewPager2;

import com.davemorrissey.labs.subscaleview.ImageSource;
import com.davemorrissey.labs.subscaleview.SubsamplingScaleImageView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * 原生漫画查看器（盖在网页上面的一层）。三种看法：
 * - 翻页：一次一页；平板横放时两页并排（封面可单独一页，横版大图单独一页），可从右往左翻
 * - 条漫：一页接一页往下滚，可双指放大
 * 翻页模式用大图分块解码，放大到很大也清楚。进度、阅读时长和网页阅读器存在同一个地方。
 */
@SuppressLint("ViewConstructor")
final class ReaderOverlay extends FrameLayout {
    private final NativeHost host;
    private final String comicId;
    private final int requestedPage;
    private final boolean preview;
    private final SharedPreferences prefs;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService work = Executors.newFixedThreadPool(2);
    private final PageCache cache;
    private final File spreadDir;
    private final long openedAt = SystemClock.elapsedRealtime();

    // 数据
    private String title = "";
    private final List<String> pages = new ArrayList<>();
    private final List<Float> ratios = new ArrayList<>(); // 高 / 宽，0 表示不知道
    private final List<int[]> chapters = new ArrayList<>();
    private final List<String> chapterTitles = new ArrayList<>();
    private int page = 1;
    private int savedPage;
    private boolean closed;
    private volatile String note = "";

    // 设置
    private boolean scrollMode;
    private boolean spreadAuto;
    private boolean rtl;
    private boolean coverAlone;
    private boolean volumeKeys;

    // 界面
    private final FrameLayout content;
    private final ProgressBar loading;
    private final TextView message;
    private final FrameLayout menu;
    private final TextView titleView;
    private final TextView pageView;
    private final TextView noteView;
    private final SeekBar seekBar;
    private final TextView modeChip;
    private final TextView spreadChip;
    private final TextView dirChip;
    private final TextView coverChip;
    private final TextView volumeChip;
    private final TextView chapterChip;
    private View sheet;

    private ViewPager2 pager;
    private PagedAdapter pagedAdapter;
    private final List<int[]> spreads = new ArrayList<>();
    private RecyclerView strip;
    private ZoomFrame zoom;
    private StripAdapter stripAdapter;
    private LinearLayoutManager stripLayout;
    private final LruCache<String, Bitmap> stripBitmaps;

    ReaderOverlay(NativeHost host, String comicId, int requestedPage, boolean preview) {
        super(host.activity());
        this.host = host;
        this.comicId = comicId;
        this.requestedPage = requestedPage;
        this.preview = preview;
        Context c = getContext();
        prefs = c.getSharedPreferences("native_reader", Context.MODE_PRIVATE);
        scrollMode = "scroll".equals(prefs.getString("mode", "paged"));
        spreadAuto = !"off".equals(prefs.getString("spread", "auto"));
        rtl = prefs.getBoolean("rtl", false);
        coverAlone = prefs.getBoolean("cover", true);
        volumeKeys = prefs.getBoolean("volume", true);
        cache = new PageCache(c, host.pin());
        spreadDir = new File(c.getCacheDir(), "reader_spreads");
        //noinspection ResultOfMethodCallIgnored
        spreadDir.mkdirs();
        int memory = (int) Math.min(Runtime.getRuntime().maxMemory() / 5, 256L * 1024 * 1024);
        stripBitmaps = new LruCache<String, Bitmap>(memory) {
            @Override
            protected int sizeOf(String key, Bitmap value) {
                return value.getAllocationByteCount();
            }
        };

        setBackgroundColor(Color.BLACK);
        setClickable(true);
        setFocusable(true);

        content = new FrameLayout(c);
        addView(content, match());

        loading = new ProgressBar(c);
        addView(loading, Ui.frame(Ui.dp(c, 48), Ui.dp(c, 48), Gravity.CENTER));
        message = Ui.text(c, "", 15, Ui.TEXT_2, false);
        message.setSingleLine(false);
        message.setGravity(Gravity.CENTER);
        message.setVisibility(GONE);
        addView(message, Ui.frame(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        // ---- 菜单（点屏幕中间呼出）
        menu = new FrameLayout(c);
        menu.setVisibility(GONE);
        addView(menu, match());

        LinearLayout top = new LinearLayout(c);
        top.setOrientation(LinearLayout.HORIZONTAL);
        top.setGravity(Gravity.CENTER_VERTICAL);
        top.setPadding(Ui.dp(c, 12), Ui.dp(c, 12), Ui.dp(c, 24), Ui.dp(c, 12));
        top.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{0xE6000000, 0xB3000000}));
        top.setClickable(true);
        top.addView(Ui.icon(c, R.drawable.ic_back, 48, v -> close()));
        titleView = Ui.text(c, "", 17, Color.WHITE, true);
        titleView.setPadding(Ui.dp(c, 8), 0, Ui.dp(c, 16), 0);
        top.addView(titleView, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        pageView = Ui.text(c, "", 15, Ui.TEXT_2, false);
        top.addView(pageView);
        menu.addView(top, Ui.frame(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP));

        LinearLayout bottom = new LinearLayout(c);
        bottom.setOrientation(LinearLayout.VERTICAL);
        bottom.setPadding(Ui.dp(c, 24), Ui.dp(c, 12), Ui.dp(c, 24), Ui.dp(c, 20));
        bottom.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, new int[]{0xE6000000, 0xB3000000}));
        bottom.setClickable(true);
        noteView = Ui.text(c, "", 13, Ui.TEXT_2, false);
        noteView.setVisibility(GONE);
        bottom.addView(noteView);
        seekBar = new SeekBar(c);
        seekBar.setPadding(Ui.dp(c, 8), Ui.dp(c, 12), Ui.dp(c, 8), Ui.dp(c, 12));
        bottom.addView(seekBar, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        LinearLayout chips = new LinearLayout(c);
        chips.setOrientation(LinearLayout.HORIZONTAL);
        chips.setGravity(Gravity.CENTER);
        modeChip = addChip(chips, v -> setScrollMode(!scrollMode));
        spreadChip = addChip(chips, v -> {
            spreadAuto = !spreadAuto;
            prefs.edit().putString("spread", spreadAuto ? "auto" : "off").apply();
            rebuild();
        });
        dirChip = addChip(chips, v -> {
            rtl = !rtl;
            prefs.edit().putBoolean("rtl", rtl).apply();
            rebuild();
        });
        coverChip = addChip(chips, v -> {
            coverAlone = !coverAlone;
            prefs.edit().putBoolean("cover", coverAlone).apply();
            rebuild();
        });
        volumeChip = addChip(chips, v -> {
            volumeKeys = !volumeKeys;
            prefs.edit().putBoolean("volume", volumeKeys).apply();
            refreshMenu();
        });
        chapterChip = addChip(chips, v -> showChapters());
        bottom.addView(chips);
        menu.addView(bottom, Ui.frame(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));

        seekBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar bar, int progress, boolean fromUser) {
                if (fromUser) pageView.setText((progress + 1) + " / " + pages.size());
            }

            @Override
            public void onStartTrackingTouch(SeekBar bar) {
            }

            @Override
            public void onStopTrackingTouch(SeekBar bar) {
                jump(bar.getProgress() + 1);
            }
        });

        refreshMenu();
        work.execute(this::load);
    }

    private TextView addChip(LinearLayout row, View.OnClickListener click) {
        TextView chip = Ui.chip(getContext(), "", click);
        LinearLayout.LayoutParams lp = Ui.wrap();
        lp.setMargins(Ui.dp(getContext(), 4), Ui.dp(getContext(), 4), Ui.dp(getContext(), 4), 0);
        row.addView(chip, lp);
        return chip;
    }

    private static FrameLayout.LayoutParams match() {
        return new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    // ================================================================ 取数据（后台线程）

    private void load() {
        try {
            if (preview) loadPreview();
            else loadComic();
        } catch (Exception e) {
            ui.post(() -> fail(e.getMessage() == null ? "打不开这本漫画" : e.getMessage()));
        }
    }

    private void loadComic() throws Exception {
        Object payload = Http.api(host, "GET", "/v1/comic/images?comic_id=" + Http.encode(comicId), null, 120);
        int count;
        if (payload instanceof JSONObject) {
            JSONObject obj = (JSONObject) payload;
            if (obj.optJSONObject("password_required") != null && obj.optJSONObject("password_required").length() > 0) {
                // 压缩包要密码：网页阅读器里有输密码的界面
                ui.post(() -> openInWeb("这本漫画的压缩包要密码，改用网页阅读器"));
                return;
            }
            count = Http.array(obj.opt("images")).length();
        } else {
            count = Http.array(payload).length();
        }
        if (count == 0) throw new IllegalStateException("这本漫画没有可以显示的页面");
        JSONObject detail = Http.object(host, "/v1/comic/detail?comic_id=" + Http.encode(comicId));
        JSONArray dims = Http.array(Http.object(host, "/v1/comic/page_dims?comic_id=" + Http.encode(comicId)).opt("dims"));
        List<String> urls = new ArrayList<>();
        List<Float> rs = new ArrayList<>();
        for (int i = 1; i <= count; i++) {
            urls.add(host.origin() + "/api/v1/comic/image?comic_id=" + Http.encode(comicId) + "&page_num=" + i);
            rs.add(ratio(dims, i - 1));
        }
        JSONArray chapterList = detail.optJSONArray("chapters");
        List<int[]> ch = new ArrayList<>();
        List<String> chTitles = new ArrayList<>();
        if (chapterList != null) {
            for (int i = 0; i < chapterList.length(); i++) {
                JSONObject item = chapterList.optJSONObject(i);
                if (item == null || item.optInt("start_page") <= 0) continue;
                ch.add(new int[]{item.optInt("start_page")});
                chTitles.add(item.optString("title"));
            }
        }
        int start = requestedPage > 0 ? requestedPage : detail.optInt("current_page", 1);
        String name = detail.optString("title");
        ui.post(() -> ready(name, urls, rs, ch, chTitles, start));
    }

    private static float ratio(JSONArray dims, int index) {
        JSONArray pair = dims.optJSONArray(index);
        if (pair == null || pair.length() < 2 || pair.optDouble(0) <= 0) return 0f;
        return (float) (pair.optDouble(1) / pair.optDouble(0));
    }

    private List<Integer> cachedPreviewPages() {
        JSONObject status = Http.object(host, "/v1/recommendation/cache/status?recommendation_id=" + Http.encode(comicId));
        JSONArray list = Http.array(status.opt("cached_pages"));
        Set<Integer> set = new HashSet<>();
        for (int i = 0; i < list.length(); i++) if (list.optInt(i) > 0) set.add(list.optInt(i));
        List<Integer> out = new ArrayList<>(set);
        java.util.Collections.sort(out);
        return out;
    }

    /** 预览库的漫画：先让电脑下载到缓存，边下边看 */
    private void loadPreview() throws Exception {
        JSONObject detail = Http.object(host, "/v1/recommendation/detail?recommendation_id=" + Http.encode(comicId));
        String name = detail.optString("title");
        int declared = detail.optInt("total_page");
        List<Integer> cached = cachedPreviewPages();
        if (cached.isEmpty() || cached.size() < declared) {
            note = "正在下载到电脑缓存…";
            new Thread(() -> {
                try {
                    Http.api(host, "POST", "/v1/recommendation/cache/download", new JSONObject().put("recommendation_id", comicId), 1800);
                    note = "";
                } catch (Exception e) {
                    note = "下载失败，只显示已缓存的页面";
                }
            }, "ulw-preview-download").start();
            long started = SystemClock.elapsedRealtime();
            while (cached.isEmpty() && !closed && note.startsWith("正在") && SystemClock.elapsedRealtime() - started < 60_000) {
                Thread.sleep(500);
                cached = cachedPreviewPages();
            }
        }
        if (cached.isEmpty()) throw new IllegalStateException("还没有缓存好的页面，稍后再试");
        JSONArray dims = Http.array(Http.object(host, "/v1/recommendation/cache/page_dims?recommendation_id=" + Http.encode(comicId)).opt("dims"));
        List<String> urls = new ArrayList<>();
        List<Float> rs = new ArrayList<>();
        fillPreview(cached, dims, urls, rs);
        int start = requestedPage > 0 ? requestedPage : detail.optInt("current_page", 1);
        ui.post(() -> ready(name, urls, rs, new ArrayList<>(), new ArrayList<>(), start));
        // 还在下：每秒看看又下好了几页
        while (!closed && note.startsWith("正在")) {
            Thread.sleep(1000);
            List<Integer> latest = cachedPreviewPages();
            String text = declared > 0 ? "正在下载到电脑缓存… " + latest.size() + "/" + declared : "正在下载到电脑缓存… " + latest.size() + " 页";
            List<String> moreUrls = new ArrayList<>();
            List<Float> moreRatios = new ArrayList<>();
            fillPreview(latest, dims, moreUrls, moreRatios);
            ui.post(() -> previewGrew(moreUrls, moreRatios, text));
        }
        ui.post(() -> previewGrew(null, null, note));
    }

    private void fillPreview(List<Integer> numbers, JSONArray dims, List<String> urls, List<Float> rs) {
        for (int n : numbers) {
            urls.add(host.origin() + "/api/v1/recommendation/cache/image?recommendation_id=" + Http.encode(comicId) + "&page_num=" + n);
            rs.add(ratio(dims, n - 1));
        }
    }

    private void previewGrew(List<String> urls, List<Float> rs, String text) {
        if (closed) return;
        noteView.setText(text);
        noteView.setVisibility(text == null || text.isEmpty() ? GONE : VISIBLE);
        if (urls == null || urls.size() <= pages.size()) return;
        pages.clear();
        pages.addAll(urls);
        ratios.clear();
        ratios.addAll(rs);
        rebuild();
    }

    private void fail(String text) {
        if (closed) return;
        loading.setVisibility(GONE);
        message.setText(text + "\n\n点左上角返回");
        message.setVisibility(VISIBLE);
        menu.setVisibility(VISIBLE);
    }

    private void openInWeb(String text) {
        host.toast(text);
        JSONObject out = new JSONObject();
        try {
            String path = (preview ? "/recommendation-reader/" : "/reader/") + comicId + "?web=1"
                    + (requestedPage > 0 ? "&page=" + requestedPage : "");
            out.put("path", path);
        } catch (Exception ignored) {
        }
        closed = true;
        work.shutdownNow();
        cache.shutdown();
        host.emit("native.open", out);
        host.closeOverlay(this);
    }

    private void ready(String name, List<String> urls, List<Float> rs, List<int[]> ch, List<String> chTitles, int start) {
        if (closed) return;
        title = name;
        pages.clear();
        pages.addAll(urls);
        ratios.clear();
        ratios.addAll(rs);
        chapters.clear();
        chapters.addAll(ch);
        chapterTitles.clear();
        chapterTitles.addAll(chTitles);
        page = Math.max(1, Math.min(pages.size(), start));
        savedPage = page;
        loading.setVisibility(GONE);
        noteView.setText(note);
        noteView.setVisibility(note.isEmpty() ? GONE : VISIBLE);
        rebuild();
    }

    // ================================================================ 排版

    private boolean landscape() {
        return getWidth() > getHeight();
    }

    private boolean spreadOn() {
        return spreadAuto && landscape() && !scrollMode;
    }

    private float ratioOf(int number) {
        float r = number >= 1 && number <= ratios.size() ? ratios.get(number - 1) : 0f;
        return r > 0 ? r : 1.42f;
    }

    /** 横版大图（宽比高长）单独占一屏 */
    private boolean wide(int number) {
        return ratioOf(number) < 1f;
    }

    private void buildSpreads() {
        spreads.clear();
        int n = pages.size();
        boolean two = spreadOn();
        int i = 1;
        while (i <= n) {
            boolean alone = !two || wide(i) || (coverAlone && i == 1) || i == n || wide(i + 1);
            if (alone) {
                spreads.add(new int[]{i});
                i += 1;
            } else {
                spreads.add(new int[]{i, i + 1});
                i += 2;
            }
        }
    }

    private int spreadIndexOf(int number) {
        for (int i = 0; i < spreads.size(); i++) {
            for (int p : spreads.get(i)) if (p == number) return i;
        }
        return 0;
    }

    /** 换模式、旋转屏幕、下了新页：重新排版，停在当前页 */
    private void rebuild() {
        if (pages.isEmpty() || closed) return;
        int keep = page;
        content.removeAllViews();
        pager = null;
        strip = null;
        zoom = null;
        if (scrollMode) {
            buildStrip(keep);
        } else {
            buildPager(keep);
        }
        refreshMenu();
    }

    private int lastWidth;
    private int lastHeight;

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        boolean flipped = (w > h) != (lastWidth > lastHeight);
        lastWidth = w;
        lastHeight = h;
        // 平板转了方向：双页 / 单页要重新排
        if (flipped && !pages.isEmpty()) post(this::rebuild);
    }

    // ---------------------------------------------------------------- 翻页

    private void buildPager(int keep) {
        buildSpreads();
        pager = new ViewPager2(getContext());
        pager.setLayoutDirection(rtl ? LAYOUT_DIRECTION_RTL : LAYOUT_DIRECTION_LTR);
        pager.setOffscreenPageLimit(1);
        pagedAdapter = new PagedAdapter();
        pager.setAdapter(pagedAdapter);
        pager.setCurrentItem(spreadIndexOf(keep), false);
        pager.registerOnPageChangeCallback(new ViewPager2.OnPageChangeCallback() {
            @Override
            public void onPageSelected(int position) {
                if (position < 0 || position >= spreads.size()) return;
                int[] s = spreads.get(position);
                pageChanged(s[s.length - 1] == page ? page : s[0]);
                preload(position);
            }
        });
        content.addView(pager, match());
        preload(pager.getCurrentItem());
    }

    private void preload(int spreadIndex) {
        for (int i = spreadIndex - 1; i <= spreadIndex + 3; i++) {
            if (i < 0 || i >= spreads.size()) continue;
            for (int p : spreads.get(i)) cache.fetch(pages.get(p - 1), null);
        }
    }

    private final class PagedHolder extends RecyclerView.ViewHolder {
        final SubsamplingScaleImageView image;
        final ProgressBar spinner;
        String key = "";

        PagedHolder(FrameLayout root, SubsamplingScaleImageView image, ProgressBar spinner) {
            super(root);
            this.image = image;
            this.spinner = spinner;
        }
    }

    private final class PagedAdapter extends RecyclerView.Adapter<PagedHolder> {
        @NonNull
        @Override
        public PagedHolder onCreateViewHolder(@NonNull ViewGroup parent, int viewType) {
            Context c = parent.getContext();
            FrameLayout root = new FrameLayout(c);
            root.setLayoutParams(new RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            // 页面内容本身不跟着 RTL 镜像
            root.setLayoutDirection(LAYOUT_DIRECTION_LTR);
            SubsamplingScaleImageView image = new SubsamplingScaleImageView(c);
            image.setMinimumScaleType(SubsamplingScaleImageView.SCALE_TYPE_CENTER_INSIDE);
            image.setDoubleTapZoomStyle(SubsamplingScaleImageView.ZOOM_FOCUS_FIXED);
            image.setDoubleTapZoomScale(2.5f);
            image.setMaxScale(6f);
            image.setOrientation(SubsamplingScaleImageView.ORIENTATION_USE_EXIF);
            image.setBackgroundColor(Color.BLACK);
            GestureDetector taps = new GestureDetector(c, new GestureDetector.SimpleOnGestureListener() {
                @Override
                public boolean onSingleTapConfirmed(MotionEvent e) {
                    tapPaged(e.getX() / Math.max(1, image.getWidth()));
                    return true;
                }
            });
            image.setOnTouchListener((v, e) -> {
                taps.onTouchEvent(e);
                return false;
            });
            root.addView(image, match());
            ProgressBar spinner = new ProgressBar(c);
            root.addView(spinner, Ui.frame(Ui.dp(c, 40), Ui.dp(c, 40), Gravity.CENTER));
            return new PagedHolder(root, image, spinner);
        }

        @Override
        public void onBindViewHolder(@NonNull PagedHolder holder, int position) {
            int[] s = spreads.get(position);
            String key = s.length == 1 ? "p" + s[0] : "s" + s[0] + "-" + s[1] + (rtl ? "r" : "l");
            holder.key = key;
            holder.image.recycle();
            holder.spinner.setVisibility(VISIBLE);
            if (s.length == 1) {
                cache.fetch(pages.get(s[0] - 1), file -> {
                    if (!key.equals(holder.key)) return;
                    show(holder, file);
                });
            } else {
                loadSpread(s, file -> {
                    if (!key.equals(holder.key)) return;
                    show(holder, file);
                });
            }
        }

        private void show(PagedHolder holder, File file) {
            holder.spinner.setVisibility(GONE);
            if (file == null) {
                holder.image.recycle();
                host.toast("有一页没加载出来");
                return;
            }
            holder.image.setImage(ImageSource.uri(Uri.fromFile(file)));
        }

        @Override
        public void onViewRecycled(@NonNull PagedHolder holder) {
            holder.key = "";
            holder.image.recycle();
        }

        @Override
        public int getItemCount() {
            return spreads.size();
        }
    }

    /** 两页拼成一张图（顺序按翻页方向），再交给分块解码 */
    private void loadSpread(int[] s, PageCache.Callback done) {
        String a = pages.get(s[0] - 1);
        String b = pages.get(s[1] - 1);
        File out = new File(spreadDir, PageCache.hash(a + "|" + b + "|" + rtl) + ".jpg");
        if (out.length() > 0) {
            done.done(out);
            return;
        }
        cache.fetch(a, fa -> cache.fetch(b, fb -> {
            if (fa == null || fb == null) {
                done.done(null);
                return;
            }
            boolean reverse = rtl;
            work.execute(() -> {
                File result = merge(reverse ? fb : fa, reverse ? fa : fb, out) ? out : null;
                ui.post(() -> {
                    if (!closed) done.done(result);
                });
            });
        }));
    }

    private static boolean merge(File left, File right, File out) {
        Bitmap l = decodeLimited(left, 3000);
        Bitmap r = decodeLimited(right, 3000);
        if (l == null || r == null) return false;
        int height = Math.max(l.getHeight(), r.getHeight());
        int lw = Math.round(l.getWidth() * (height / (float) l.getHeight()));
        int rw = Math.round(r.getWidth() * (height / (float) r.getHeight()));
        Bitmap canvasBitmap = Bitmap.createBitmap(lw + rw, height, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(canvasBitmap);
        canvas.drawColor(Color.BLACK);
        Paint paint = new Paint(Paint.FILTER_BITMAP_FLAG);
        canvas.drawBitmap(l, null, new Rect(0, 0, lw, height), paint);
        canvas.drawBitmap(r, null, new Rect(lw, 0, lw + rw, height), paint);
        l.recycle();
        r.recycle();
        File tmp = new File(out.getPath() + ".part");
        try (FileOutputStream stream = new FileOutputStream(tmp)) {
            canvasBitmap.compress(Bitmap.CompressFormat.JPEG, 92, stream);
        } catch (Exception e) {
            return false;
        } finally {
            canvasBitmap.recycle();
        }
        return tmp.renameTo(out);
    }

    /** 解码时按 2 的倍数缩小，高不超过 maxHeight */
    private static Bitmap decodeLimited(File file, int maxHeight) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(file.getPath(), bounds);
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null;
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = 1;
        while (bounds.outHeight / (opts.inSampleSize * 2) >= maxHeight) opts.inSampleSize *= 2;
        return BitmapFactory.decodeFile(file.getPath(), opts);
    }

    private void tapPaged(float x) {
        if (menu.getVisibility() == VISIBLE) {
            menu.setVisibility(GONE);
            return;
        }
        boolean right = x > 0.7f;
        boolean left = x < 0.3f;
        if (!left && !right) {
            showMenu();
            return;
        }
        // 从右往左看时，点左边是下一页
        boolean forward = rtl ? left : right;
        if (pager == null) return;
        int target = pager.getCurrentItem() + (forward ? 1 : -1);
        if (target >= 0 && target < spreads.size()) pager.setCurrentItem(target, true);
    }

    // ---------------------------------------------------------------- 条漫

    private void buildStrip(int keep) {
        strip = new RecyclerView(getContext());
        stripLayout = new LinearLayoutManager(getContext());
        strip.setLayoutManager(stripLayout);
        strip.setItemViewCacheSize(4);
        stripAdapter = new StripAdapter();
        strip.setAdapter(stripAdapter);
        zoom = new ZoomFrame(getContext(), strip, (x, y) -> tapStrip(x / Math.max(1, getWidth())));
        content.addView(zoom, match());
        stripLayout.scrollToPositionWithOffset(keep - 1, 0);
        strip.addOnScrollListener(new RecyclerView.OnScrollListener() {
            @Override
            public void onScrolled(@NonNull RecyclerView rv, int dx, int dy) {
                // 屏幕上三分之一处的那一页算当前页
                View v = rv.findChildViewUnder(rv.getWidth() / 2f, rv.getHeight() / 3f);
                if (v == null) return;
                int position = rv.getChildAdapterPosition(v);
                if (position >= 0) pageChanged(position + 1);
            }
        });
    }

    private void tapStrip(float x) {
        if (menu.getVisibility() == VISIBLE) {
            menu.setVisibility(GONE);
            return;
        }
        if (x > 0.3f && x < 0.7f) {
            showMenu();
            return;
        }
        scrollScreen(x >= 0.7f ? 1 : -1);
    }

    private void scrollScreen(int direction) {
        if (strip == null) return;
        strip.smoothScrollBy(0, Math.round(direction * strip.getHeight() * 0.85f));
    }

    private static final class StripHolder extends RecyclerView.ViewHolder {
        final ImageView image;
        String url = "";

        StripHolder(ImageView image) {
            super(image);
            this.image = image;
        }
    }

    private final class StripAdapter extends RecyclerView.Adapter<StripHolder> {
        @NonNull
        @Override
        public StripHolder onCreateViewHolder(@NonNull ViewGroup parent, int viewType) {
            ImageView image = new ImageView(parent.getContext());
            image.setScaleType(ImageView.ScaleType.FIT_XY);
            image.setBackgroundColor(0xFF111111);
            image.setLayoutParams(new RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 100));
            return new StripHolder(image);
        }

        @Override
        public void onBindViewHolder(@NonNull StripHolder holder, int position) {
            int width = strip != null && strip.getWidth() > 0 ? strip.getWidth() : getWidth();
            String url = pages.get(position);
            holder.url = url;
            Bitmap hit = stripBitmaps.get(url);
            setHeight(holder.image, width, hit != null ? hit.getHeight() / (float) hit.getWidth() : ratioOf(position + 1));
            holder.image.setImageBitmap(hit);
            if (hit != null) return;
            cache.fetch(url, file -> {
                if (file == null || !url.equals(holder.url)) return;
                work.execute(() -> {
                    Bitmap bitmap = decodeForWidth(file, Math.max(1, width));
                    ui.post(() -> {
                        if (bitmap == null || closed) return;
                        stripBitmaps.put(url, bitmap);
                        if (!url.equals(holder.url)) return;
                        setHeight(holder.image, width, bitmap.getHeight() / (float) bitmap.getWidth());
                        holder.image.setImageBitmap(bitmap);
                    });
                });
            });
            // 往下多准备几页
            for (int i = position + 1; i <= position + 3 && i < pages.size(); i++) cache.fetch(pages.get(i), null);
        }

        @Override
        public void onViewRecycled(@NonNull StripHolder holder) {
            holder.url = "";
            holder.image.setImageBitmap(null);
        }

        @Override
        public int getItemCount() {
            return pages.size();
        }
    }

    private static void setHeight(View view, int width, float ratio) {
        ViewGroup.LayoutParams lp = view.getLayoutParams();
        int height = Math.max(1, Math.round(width * ratio));
        if (lp.height != height) {
            lp.height = height;
            view.setLayoutParams(lp);
        }
    }

    /** 条漫按屏幕宽度解码（太长的图再缩一点，免得占满内存） */
    private static Bitmap decodeForWidth(File file, int width) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(file.getPath(), bounds);
        if (bounds.outWidth <= 0) return null;
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = 1;
        while (bounds.outWidth / (opts.inSampleSize * 2) >= width
                || bounds.outHeight / opts.inSampleSize > 12000) {
            opts.inSampleSize *= 2;
        }
        return BitmapFactory.decodeFile(file.getPath(), opts);
    }

    // ================================================================ 当前页 / 菜单

    private void pageChanged(int number) {
        if (number == page) return;
        page = number;
        refreshPageLabel();
        ui.removeCallbacks(saveSoon);
        ui.postDelayed(saveSoon, 1500);
    }

    private void jump(int number) {
        int target = Math.max(1, Math.min(pages.size(), number));
        page = target;
        if (pager != null) {
            pager.setCurrentItem(spreadIndexOf(target), false);
        } else if (stripLayout != null) {
            stripLayout.scrollToPositionWithOffset(target - 1, 0);
        }
        refreshPageLabel();
        ui.removeCallbacks(saveSoon);
        ui.postDelayed(saveSoon, 1500);
    }

    private void refreshPageLabel() {
        String label = page + " / " + pages.size();
        if (pager != null && pager.getCurrentItem() < spreads.size()) {
            int[] s = spreads.get(pager.getCurrentItem());
            if (s.length == 2) label = s[0] + "-" + s[1] + " / " + pages.size();
        }
        pageView.setText(label);
        seekBar.setMax(Math.max(0, pages.size() - 1));
        seekBar.setProgress(page - 1);
    }

    private void refreshMenu() {
        titleView.setText(title);
        modeChip.setText(scrollMode ? "条漫" : "翻页");
        spreadChip.setText(spreadAuto ? "横屏双页：开" : "横屏双页：关");
        spreadChip.setVisibility(scrollMode ? GONE : VISIBLE);
        dirChip.setText(rtl ? "从右往左" : "从左往右");
        dirChip.setVisibility(scrollMode ? GONE : VISIBLE);
        coverChip.setText(coverAlone ? "封面单独：开" : "封面单独：关");
        coverChip.setVisibility(!scrollMode && spreadAuto ? VISIBLE : GONE);
        volumeChip.setText(volumeKeys ? "音量键翻页：开" : "音量键翻页：关");
        chapterChip.setText("章节");
        chapterChip.setVisibility(chapters.isEmpty() ? GONE : VISIBLE);
        seekBar.setLayoutDirection(rtl && !scrollMode ? LAYOUT_DIRECTION_RTL : LAYOUT_DIRECTION_LTR);
        refreshPageLabel();
    }

    private void showMenu() {
        refreshMenu();
        menu.setVisibility(VISIBLE);
    }

    private void setScrollMode(boolean on) {
        scrollMode = on;
        prefs.edit().putString("mode", on ? "scroll" : "paged").apply();
        rebuild();
    }

    private void showChapters() {
        List<Ui.Option> options = new ArrayList<>();
        int current = -1;
        for (int i = 0; i < chapters.size(); i++) if (chapters.get(i)[0] <= page) current = i;
        for (int i = 0; i < chapters.size(); i++) {
            int start = chapters.get(i)[0];
            String name = chapterTitles.get(i);
            options.add(new Ui.Option(name.isEmpty() ? "第 " + (i + 1) + " 章" : name, "第 " + start + " 页起", i == current,
                    () -> jump(start)));
        }
        if (sheet != null) removeView(sheet);
        sheet = Ui.sheet(this, "章节", options, () -> sheet = null);
    }

    // ================================================================ 按键 / 返回 / 保存

    /** 音量键翻页（MainActivity 转过来）；返回 true 表示用掉了 */
    boolean onKey(KeyEvent event) {
        int key = event.getKeyCode();
        if (!volumeKeys || (key != KeyEvent.KEYCODE_VOLUME_DOWN && key != KeyEvent.KEYCODE_VOLUME_UP)) return false;
        if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
            int dir = key == KeyEvent.KEYCODE_VOLUME_DOWN ? 1 : -1;
            if (pager != null) {
                int target = pager.getCurrentItem() + dir;
                if (target >= 0 && target < spreads.size()) pager.setCurrentItem(target, true);
            } else {
                scrollScreen(dir);
            }
        }
        return true;
    }

    boolean onBack() {
        if (sheet != null) {
            removeView(sheet);
            sheet = null;
            return true;
        }
        if (zoom != null && zoom.scale() > 1f) {
            zoom.reset();
            return true;
        }
        close();
        return true;
    }

    private final Runnable saveSoon = this::save;

    private void save() {
        if (pages.isEmpty() || page == savedPage) return;
        savedPage = page;
        JSONObject body = new JSONObject();
        try {
            body.put(preview ? "recommendation_id" : "comic_id", comicId);
            body.put("current_page", page);
        } catch (Exception ignored) {
        }
        Http.send(host, "PUT", preview ? "/v1/recommendation/progress" : "/v1/comic/progress", body);
    }

    void close() {
        if (closed) return;
        ui.removeCallbacks(saveSoon);
        save();
        closed = true;
        long seconds = (SystemClock.elapsedRealtime() - openedAt) / 1000;
        if (seconds >= 3 && !preview && !pages.isEmpty()) {
            JSONObject body = new JSONObject();
            try {
                body.put("comic_id", comicId);
                body.put("read_seconds", seconds);
            } catch (Exception ignored) {
            }
            Http.send(host, "POST", "/v1/comic/activity", body);
        }
        JSONObject out = new JSONObject();
        try {
            out.put("id", comicId);
            out.put("page", page);
            out.put("preview", preview);
        } catch (Exception ignored) {
        }
        host.emit("native.readerClosed", out);
        ui.removeCallbacksAndMessages(null);
        work.shutdownNow();
        cache.shutdown();
        stripBitmaps.evictAll();
        host.closeOverlay(this);
    }
}
