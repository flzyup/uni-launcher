package xyz.i4o.uni.launcher;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.media.MediaPlayer;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.TextUtils;
import android.text.format.Formatter;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;
import android.widget.VideoView;
import java.io.File;
import java.io.InputStream;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * Built-in wallpaper picker: sources on the left, a three-column media grid in the middle,
 * and the preview/spec inspector on the right. Sizes below are design pixels of the
 * 1920 x 1080 board and get multiplied by one scale factor at runtime.
 */
public final class WallpaperPickerActivity extends Activity {
    private static final int REQUEST_READ = 4207;
    private static final int SOURCE_LOCAL = 0;
    private static final int SOURCE_TRANSFERRED = 1;
    private static final int FILTER_ALL = 0;
    private static final int FILTER_IMAGE = 1;
    private static final int FILTER_VIDEO = 2;

    static final String EXTRA_THEME = "themeStyle";
    static final String EXTRA_TRANSFER = "openTransfer";

    private WallpaperPickerTheme theme;
    private float scale = 1f;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService thumbs = Executors.newFixedThreadPool(3);
    private final ExecutorService mediaScanner = Executors.newSingleThreadExecutor();

    private final List<WallpaperPickerMedia.Item> localItems = new ArrayList<>();
    private final List<WallpaperPickerMedia.Item> transferredItems = new ArrayList<>();
    private final List<WallpaperPickerCard> cards = new ArrayList<>();

    private int source = SOURCE_LOCAL;
    private int filter = FILTER_ALL;
    private WallpaperPickerMedia.Item selected;
    private int renderTicket;
    private boolean loading;
    private boolean blocked;
    private String blockReason = "";
    private WallpaperPickerMedia.Item lastTapped;

    private LinearLayout sidebarNav;
    private LinearLayout pillRow;
    private final List<NavRow> navRows = new ArrayList<>();
    private final List<Pill> pills = new ArrayList<>();
    private LinearLayout grid;
    private ScrollView gridScroll;
    private TextView crumbRoot;
    private TextView crumbLeaf;
    private TextView crumbSep;
    private TextView crumbCount;
    private TextView loadingLabel;
    private LinearLayout emptyState;
    private TextView emptyTitle;
    private TextView emptyBody;

    private ImageView heroImage;
    private View heroPlay;
    private LinearLayout heroMeta;
    private TextView heroTag;
    private TextView heroNow;
    private TextView heroDur;
    private ProgressBar heroProgress;

    private TextView infoName;
    private TextView infoSub;
    private WallpaperPickerIcon specStateIcon;
    private TextView specState;
    private TextView specAName;
    private TextView specAValue;
    private TextView specBName;
    private TextView specBValue;
    private TextView specCName;
    private TextView specCValue;
    private TextView detailLoc;
    private TextView detailTime;
    private TextView noteText;
    private FrameLayout applyButton;
    private TextView applyLabel;
    private WallpaperPickerIcon applyIcon;
    private View inspectorIdle;
    private View inspectorBody;

    private FrameLayout previewOverlay;
    private VideoView previewVideo;
    private ImageView previewImage;
    private TextView previewName;
    private TextView previewTime;
    private TextView previewMeta;
    private TextView previewCaption;
    private View previewPlayButton;
    private WallpaperPickerIcon previewPlayIcon;
    private View previewControls;
    private ProgressBar previewProgress;
    private WallpaperPickerMedia.Item previewItem;
    private boolean previewPlaying;
    private boolean previewPrepared;
    private long lastTap;
    private int heroTicket;

    private static final class NavRow {
        final LinearLayout row;
        final FrameLayout iconBox;
        final WallpaperPickerIcon icon;
        final TextView label;
        final TextView count;
        final int source;
        final int filter;

        NavRow(LinearLayout row, FrameLayout iconBox, WallpaperPickerIcon icon, TextView label,
                TextView count, int source, int filter) {
            this.row = row;
            this.iconBox = iconBox;
            this.icon = icon;
            this.label = label;
            this.count = count;
            this.source = source;
            this.filter = filter;
        }
    }

    private static final class Pill {
        final LinearLayout row;
        final TextView label;
        final TextView count;
        final String base;
        final int filter;

        Pill(LinearLayout row, TextView label, TextView count, String base, int filter) {
            this.row = row;
            this.label = label;
            this.count = count;
            this.base = base;
            this.filter = filter;
        }
    }

    private final Runnable previewTick = new Runnable() {
        @Override public void run() {
            if (!previewPlaying || previewVideo == null) return;
            long duration = previewItem == null || previewItem.durationMs <= 0
                    ? 1 : previewItem.durationMs;
            int position = previewVideo.getCurrentPosition();
            if (position > duration) position = (int) duration;
            previewTime.setText(clock(position) + " / " + clock(duration));
            previewProgress.setProgress((int) (position * 1000 / duration));
            main.postDelayed(this, 250);
        }
    };

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        getWindow().setStatusBarColor(Color.TRANSPARENT);
        getWindow().setNavigationBarColor(Color.TRANSPARENT);
        getWindow().getDecorView().setSystemUiVisibility(
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                        | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_FULLSCREEN
                        | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);

        scale = getResources().getDisplayMetrics().widthPixels / 1920f;
        theme = WallpaperPickerTheme.resolve(themeFrom());
        buildPage();
        loadBackdrop();

        if (state != null) {
            source = state.getInt("source", SOURCE_LOCAL);
            filter = state.getInt("filter", FILTER_ALL);
        }
        String permission = android.Manifest.permission.READ_EXTERNAL_STORAGE;
        reloadMedia();
        if (checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{permission}, REQUEST_READ);
        }
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putInt("source", source);
        state.putInt("filter", filter);
    }

    @Override protected void onDestroy() {
        renderTicket++;
        main.removeCallbacksAndMessages(null);
        mediaScanner.shutdownNow();
        thumbs.shutdownNow();
        closePreview();
        WallpaperPickerMedia.clearCache();
        super.onDestroy();
    }

    private String themeFrom() {
        String requested = getIntent() == null ? null : getIntent().getStringExtra(EXTRA_THEME);
        if (!TextUtils.isEmpty(requested)) return requested;
        try {
            SharedPreferences prefs = getSharedPreferences("launcher", MODE_PRIVATE);
            JSONObject design = new JSONObject(prefs.getString("savedDesign", "{}"));
            JSONObject preferences = design.optJSONObject("preferences");
            if (preferences != null) return preferences.optString("themeStyle", null);
        } catch (Exception ignored) {
            // No saved design yet; resolve() falls back to the default skin.
        }
        return null;
    }

    private int px(float design) {
        return Math.max(1, Math.round(design * scale));
    }

    private void buildPage() {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(theme.canvas);

        ImageView backdrop = new ImageView(this);
        backdrop.setScaleType(ImageView.ScaleType.CENTER_CROP);
        root.addView(backdrop, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        View scrim = new View(this);
        scrim.setBackground(new GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                new int[]{theme.scrimTop, theme.scrimBottom}));
        root.addView(scrim, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        LinearLayout shell = WallpaperPickerUi.column(this);
        shell.setPadding(px(36), px(26), px(36), px(114));
        root.addView(shell, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        shell.addView(buildTopbar());
        shell.addView(buildWorkspace(), WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        root.addView(buildPreviewOverlay(), new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(root);
    }

    private void loadBackdrop() {
        final String asset = "flutter_assets/assets/" + theme.backdrop;
        new Thread(() -> {
            Bitmap bitmap = null;
            try (InputStream in = getAssets().open(asset)) {
                BitmapFactory.Options options = new BitmapFactory.Options();
                options.inSampleSize = 2;
                bitmap = BitmapFactory.decodeStream(in, null, options);
            } catch (Exception ignored) {
                // A missing asset leaves the canvas color, which already matches the skin.
            }
            final Bitmap loaded = bitmap;
            if (loaded == null) return;
            main.post(() -> {
                ViewGroup content = (ViewGroup) findViewById(android.R.id.content);
                if (content == null || content.getChildCount() == 0) return;
                FrameLayout root = (FrameLayout) content.getChildAt(0);
                ((ImageView) root.getChildAt(0)).setImageBitmap(loaded);
            });
        }, "uni-picker-backdrop").start();
    }

    private View buildTopbar() {
        LinearLayout bar = WallpaperPickerUi.row(this);
        bar.setLayoutParams(WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(68)));

        FrameLayout back = new FrameLayout(this);
        back.setBackground(WallpaperPickerUi.background(
                theme.surface, theme.line, Math.max(1f, scale), px(18)));
        back.setClickable(true);
        back.setOnClickListener(v -> finish());
        back.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.BACK, theme.text),
                new FrameLayout.LayoutParams(px(26), px(26), Gravity.CENTER));
        bar.addView(back, WallpaperPickerUi.lp(px(54), px(54)));

        LinearLayout titles = WallpaperPickerUi.row(this);
        titles.addView(WallpaperPickerUi.text(this, "选择壁纸", px(34), theme.text, false));
        TextView subtitle = WallpaperPickerUi.text(this,
                "从本机挑选一张图片或一段视频", px(20), theme.muted, false);
        LinearLayout.LayoutParams subtitleParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        subtitleParams.setMarginStart(px(16));
        titles.addView(subtitle, subtitleParams);
        LinearLayout.LayoutParams titlesParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        titlesParams.setMarginStart(px(18));
        bar.addView(titles, titlesParams);

        bar.addView(new View(this), WallpaperPickerUi.lp(0, 1, 1f));

        LinearLayout chip = WallpaperPickerUi.row(this);
        chip.setBackground(WallpaperPickerUi.background(
                theme.surface2, theme.line, Math.max(1f, scale), px(14)));
        chip.setPadding(px(18), 0, px(18), 0);
        chip.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.VIDEO, theme.accent),
                WallpaperPickerUi.lp(px(20), px(20)));
        TextView chipLabel = WallpaperPickerUi.text(this, "视频上限", px(18), theme.muted, false);
        LinearLayout.LayoutParams chipLabelParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        chipLabelParams.setMarginStart(px(10));
        chip.addView(chipLabel, chipLabelParams);
        TextView chipValue = WallpaperPickerUi.text(this,
                "1920 × 1080 · 30 fps", px(18), theme.text, true);
        LinearLayout.LayoutParams chipValueParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        chipValueParams.setMarginStart(px(6));
        chip.addView(chipValue, chipValueParams);
        bar.addView(chip, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, px(44)));
        return bar;
    }

    private View buildWorkspace() {
        LinearLayout workspace = WallpaperPickerUi.row(this);
        workspace.setGravity(Gravity.TOP);
        LinearLayout.LayoutParams params = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        params.topMargin = px(18);
        workspace.setLayoutParams(params);
        workspace.addView(buildSidebar(),
                WallpaperPickerUi.lp(px(292), ViewGroup.LayoutParams.MATCH_PARENT));

        LinearLayout.LayoutParams galleryParams = WallpaperPickerUi.lp(
                0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
        galleryParams.setMargins(px(20), 0, px(20), 0);
        workspace.addView(buildGallery(), galleryParams);

        workspace.addView(buildInspector(),
                WallpaperPickerUi.lp(px(500), ViewGroup.LayoutParams.MATCH_PARENT));
        return workspace;
    }

    private View buildSidebar() {
        LinearLayout sidebar = WallpaperPickerUi.column(this);
        sidebar.setBackground(WallpaperPickerUi.background(
                theme.surface, theme.line, Math.max(1f, scale), px(26)));
        sidebar.setPadding(px(14), px(16), px(14), px(14));

        TextView label = WallpaperPickerUi.text(this, "来源", px(15), theme.dim, true);
        label.setLetterSpacing(0.13f);
        LinearLayout.LayoutParams labelParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        labelParams.setMargins(px(12), px(6), 0, px(8));
        sidebar.addView(label, labelParams);

        sidebarNav = WallpaperPickerUi.column(this);
        sidebar.addView(sidebarNav);
        sidebarNav.addView(navItem(WallpaperPickerIcon.FOLDER, "本机存储", SOURCE_LOCAL, FILTER_ALL));
        sidebarNav.addView(navItem(WallpaperPickerIcon.IMAGE, "图片", SOURCE_LOCAL, FILTER_IMAGE));
        sidebarNav.addView(navItem(WallpaperPickerIcon.VIDEO, "视频", SOURCE_LOCAL, FILTER_VIDEO));

        View divider = new View(this);
        divider.setBackgroundColor(theme.line);
        LinearLayout.LayoutParams dividerParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, Math.max(1, Math.round(scale)));
        dividerParams.setMargins(px(8), px(12), px(8), px(12));
        sidebar.addView(divider, dividerParams);

        sidebar.addView(navItem(WallpaperPickerIcon.PHONE, "已传文件", SOURCE_TRANSFERRED, FILTER_ALL));
        sidebar.addView(navItem(WallpaperPickerIcon.QR, "扫码传文件", -1, FILTER_ALL));
        sidebar.addView(new View(this), WallpaperPickerUi.lp(0, 0, 1f));

        LinearLayout tip = WallpaperPickerUi.row(this);
        tip.setGravity(Gravity.TOP);
        tip.setBackground(WallpaperPickerUi.background(
                theme.surface2, theme.line, Math.max(1f, scale), px(16)));
        tip.setPadding(px(14), px(12), px(14), px(12));
        WallpaperPickerIcon tipIcon = new WallpaperPickerIcon(this, WallpaperPickerIcon.INFO, theme.accent);
        LinearLayout.LayoutParams tipIconParams = WallpaperPickerUi.lp(px(20), px(20));
        tipIconParams.topMargin = px(3);
        tip.addView(tipIcon, tipIconParams);
        LinearLayout tipCopy = WallpaperPickerUi.column(this);
        LinearLayout.LayoutParams tipCopyParams = WallpaperPickerUi.lp(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        tipCopyParams.setMarginStart(px(10));
        tip.addView(tipCopy, tipCopyParams);
        tipCopy.addView(WallpaperPickerUi.text(this, "车机本地读取", px(17), theme.text, true));
        TextView tipBody = WallpaperPickerUi.text(this,
                "图片与视频只保存在本机，无需联网即可设置为壁纸。", px(15), theme.muted, false);
        tipBody.setLineSpacing(px(3), 1f);
        LinearLayout.LayoutParams tipBodyParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        tipBodyParams.topMargin = px(3);
        tipCopy.addView(tipBody, tipBodyParams);
        sidebar.addView(tip, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        return sidebar;
    }

    private View navItem(String icon, String label, int targetSource, int targetFilter) {
        LinearLayout item = WallpaperPickerUi.row(this);
        item.setClickable(true);
        item.setFocusable(true);
        item.setPadding(px(12), 0, px(12), 0);

        FrameLayout iconBox = new FrameLayout(this);
        iconBox.setBackground(WallpaperPickerUi.background(theme.surface2, 0, 0, px(11)));
        WallpaperPickerIcon glyph = new WallpaperPickerIcon(this, icon, theme.muted);
        iconBox.addView(glyph, new FrameLayout.LayoutParams(px(21), px(21), Gravity.CENTER));
        item.addView(iconBox, WallpaperPickerUi.lp(px(36), px(36)));

        TextView text = WallpaperPickerUi.text(this, label, px(21), theme.text, false);
        text.setSingleLine(true);
        text.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams textParams = WallpaperPickerUi.lp(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        textParams.setMarginStart(px(12));
        item.addView(text, textParams);

        TextView count = WallpaperPickerUi.text(this, "", px(18), theme.muted, false);
        count.setGravity(Gravity.CENTER);
        item.addView(count);

        LinearLayout.LayoutParams params = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(60));
        params.topMargin = px(4);
        item.setLayoutParams(params);
        item.setOnClickListener(v -> onNavPressed(targetSource, targetFilter));
        navRows.add(new NavRow(item, iconBox, glyph, text, count, targetSource, targetFilter));
        return item;
    }

    private void onNavPressed(int target, int targetFilter) {
        if (target < 0) {
            openTransfer();
            return;
        }
        if (source == target && filter == targetFilter) return;
        source = target;
        filter = targetFilter;
        lastTapped = null;
        reconcileSelection();
        refreshChrome();
        renderGrid();
        renderInspector();
        gridScroll.scrollTo(0, 0);
    }

    private void openTransfer() {
        UniLog.enter(LogTags.WALLPAPER, "wallpaper/transfer", "from", "picker");
        setResult(RESULT_CANCELED, new Intent().putExtra(EXTRA_TRANSFER, true));
        finish();
    }

    private View buildGallery() {
        LinearLayout gallery = WallpaperPickerUi.column(this);
        gallery.setBackground(WallpaperPickerUi.background(
                theme.surface, theme.line, Math.max(1f, scale), px(26)));

        LinearLayout head = WallpaperPickerUi.column(this);
        head.setPadding(px(22), px(20), px(22), 0);
        gallery.addView(head, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        LinearLayout crumb = WallpaperPickerUi.row(this);
        crumbRoot = WallpaperPickerUi.text(this, "本机存储", px(20), theme.muted, false);
        crumb.addView(crumbRoot);
        crumbSep = WallpaperPickerUi.text(this, "\u203A", px(17), theme.dim, false);
        LinearLayout.LayoutParams sepParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        sepParams.setMargins(px(6), 0, px(6), 0);
        crumb.addView(crumbSep, sepParams);
        crumbLeaf = WallpaperPickerUi.text(this, "Download", px(20), theme.text, true);
        crumb.addView(crumbLeaf);
        crumb.addView(new View(this), WallpaperPickerUi.lp(0,  0, 1f));
        crumbCount = WallpaperPickerUi.text(this, "", px(18), theme.muted, false);
        crumb.addView(crumbCount);
        head.addView(crumb, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(30)));

        pillRow = WallpaperPickerUi.row(this);
        LinearLayout.LayoutParams pillParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        pillParams.topMargin = px(12);
        head.addView(pillRow, pillParams);
        pillRow.addView(pill("全部", FILTER_ALL));
        pillRow.addView(pill("图片", FILTER_IMAGE));
        pillRow.addView(pill("视频", FILTER_VIDEO));
        pillRow.addView(new View(this), WallpaperPickerUi.lp(0, 1, 1f));
        LinearLayout sort = WallpaperPickerUi.row(this);
        sort.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.SORT, theme.dim),
                WallpaperPickerUi.lp(px(18), px(18)));
        TextView sortLabel = WallpaperPickerUi.text(this, "最近修改", px(17), theme.dim, false);
        LinearLayout.LayoutParams sortParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        sortParams.setMarginStart(px(6));
        sort.addView(sortLabel, sortParams);
        pillRow.addView(sort);

        FrameLayout body = new FrameLayout(this);
        gallery.addView(body, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        gridScroll = new ScrollView(this);
        gridScroll.setFillViewport(true);
        gridScroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
        body.addView(gridScroll, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        grid = WallpaperPickerUi.column(this);
        grid.setPadding(px(22), px(14), px(22), px(18));
        gridScroll.addView(grid, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        loadingLabel = WallpaperPickerUi.text(this, "正在扫描本机图片与视频…",
                px(18), theme.muted, false);
        body.addView(loadingLabel, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        emptyState = WallpaperPickerUi.column(this);
        emptyState.setGravity(Gravity.CENTER_HORIZONTAL);
        emptyState.setVisibility(View.GONE);
        body.addView(emptyState, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        FrameLayout emptyIcon = new FrameLayout(this);
        emptyIcon.setBackground(WallpaperPickerUi.background(
                theme.surface2, theme.line, Math.max(1f, scale), px(30)));
        emptyIcon.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.PHONE, theme.muted),
                new FrameLayout.LayoutParams(px(44), px(44), Gravity.CENTER));
        LinearLayout.LayoutParams emptyIconParams = WallpaperPickerUi.lp(px(96), px(96));
        emptyIconParams.bottomMargin = px(22);
        emptyState.addView(emptyIcon, emptyIconParams);

        emptyTitle = WallpaperPickerUi.text(this, "这里还没有文件", px(26), theme.text, false);
        emptyTitle.setGravity(Gravity.CENTER);
        emptyState.addView(emptyTitle, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        emptyBody = WallpaperPickerUi.text(this,
                "用手机扫描二维码，把图片或视频直接传到车机，\n传完后会自动出现在这里。",
                px(19), theme.muted, false);
        emptyBody.setGravity(Gravity.CENTER);
        emptyBody.setLineSpacing(px(4), 1f);
        LinearLayout.LayoutParams emptyBodyParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        emptyBodyParams.topMargin = px(10);
        emptyBodyParams.bottomMargin = px(24);
        emptyState.addView(emptyBody, emptyBodyParams);

        LinearLayout emptyActions = WallpaperPickerUi.row(this);
        emptyActions.addView(ghostButton("查看全部文件", v ->
                onNavPressed(SOURCE_LOCAL, FILTER_ALL)), WallpaperPickerUi.lp(px(196), px(52)));
        LinearLayout.LayoutParams transferParams = WallpaperPickerUi.lp(px(232), px(52));
        transferParams.setMarginStart(px(12));
        emptyActions.addView(primaryButton("扫码传文件", WallpaperPickerIcon.QR,
                v -> openTransfer()), transferParams);
        emptyState.addView(emptyActions);
        return gallery;
    }

    private View pill(String label, int targetFilter) {
        LinearLayout pill = WallpaperPickerUi.row(this);
        pill.setClickable(true);
        pill.setFocusable(true);
        pill.setGravity(Gravity.CENTER);
        TextView text = WallpaperPickerUi.text(this, label, px(19), theme.muted, false);
        pill.addView(text);
        TextView count = WallpaperPickerUi.text(this, "", px(16), theme.muted, false);
        LinearLayout.LayoutParams countParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        countParams.setMarginStart(px(8));
        pill.addView(count, countParams);
        pill.setPadding(px(20), 0, px(20), 0);
        pill.setOnClickListener(v -> onNavPressed(source, targetFilter));
        LinearLayout.LayoutParams params = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, px(44));
        params.setMarginEnd(px(10));
        pill.setLayoutParams(params);
        pills.add(new Pill(pill, text, count, label, targetFilter));
        return pill;
    }

    private View buildInspector() {
        FrameLayout panel = new FrameLayout(this);
        panel.setBackground(WallpaperPickerUi.background(
                theme.surface, theme.line, Math.max(1f, scale), px(26)));

        LinearLayout body = WallpaperPickerUi.column(this);
        body.setPadding(px(18), px(18), px(18), px(18));
        panel.addView(body, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        inspectorBody = body;

        FrameLayout hero = new FrameLayout(this);
        hero.setBackgroundColor(0xFF0A1218);
        WallpaperPickerUi.clipRounded(hero, px(20));
        body.addView(hero, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(261)));

        heroImage = new ImageView(this);
        heroImage.setScaleType(ImageView.ScaleType.CENTER_CROP);
        hero.addView(heroImage, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        View heroScrim = new View(this);
        heroScrim.setBackground(new GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM, new int[]{0x42000000, 0x00000000, 0xA3000000}));
        hero.addView(heroScrim, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        LinearLayout tags = WallpaperPickerUi.row(this);
        tags.setGravity(Gravity.CENTER_VERTICAL);
        heroTag = WallpaperPickerUi.text(this, "图片预览", px(14), 0xFFF2FBFA, false);
        heroTag.setBackground(WallpaperPickerUi.background(0x99040C10, 0, 0, px(9)));
        heroTag.setPadding(px(10), 0, px(10), 0);
        heroTag.setGravity(Gravity.CENTER);
        tags.addView(heroTag, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, px(28)));
        tags.addView(new View(this), WallpaperPickerUi.lp(0, 1, 1f));
        TextView ratio = WallpaperPickerUi.text(this, "16 : 9", px(14), 0xFFF2FBFA, false);
        ratio.setBackground(WallpaperPickerUi.background(0x99040C10, 0, 0, px(9)));
        ratio.setPadding(px(10), 0, px(10), 0);
        ratio.setGravity(Gravity.CENTER);
        tags.addView(ratio, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, px(28)));
        FrameLayout.LayoutParams tagsParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP);
        tagsParams.setMargins(px(12), px(12), px(12), 0);
        hero.addView(tags, tagsParams);

        heroPlay = new FrameLayout(this);
        heroPlay.setBackground(WallpaperPickerUi.circle(0x80081818, 0x80FFFFFF,
                Math.max(2f, scale * 1.5f)));
        ((FrameLayout) heroPlay).addView(new WallpaperPickerIcon(this,
                WallpaperPickerIcon.PLAY, 0xFFFFFFFF),
                new FrameLayout.LayoutParams(px(28), px(28), Gravity.CENTER));
        heroPlay.setClickable(true);
        heroPlay.setOnClickListener(v -> openPreview(true));
        FrameLayout.LayoutParams playParams = new FrameLayout.LayoutParams(
                px(66), px(66), Gravity.CENTER);
        hero.addView(heroPlay, playParams);

        heroMeta = WallpaperPickerUi.column(this);
        FrameLayout.LayoutParams heroMetaParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM);
        heroMetaParams.setMargins(px(14), 0, px(14), px(12));
        hero.addView(heroMeta, heroMetaParams);

        heroProgress = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        heroProgress.setMax(1000);
        heroProgress.setProgressTintList(android.content.res.ColorStateList.valueOf(theme.accent));
        heroProgress.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0x44FFFFFF));
        heroProgress.setProgressDrawable(null);
        LinearLayout.LayoutParams progressParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(4));
        heroMeta.addView(heroProgress, progressParams);

        LinearLayout times = WallpaperPickerUi.row(this);
        LinearLayout.LayoutParams timesParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        timesParams.topMargin = px(6);
        heroMeta.addView(times, timesParams);
        heroNow = WallpaperPickerUi.text(this, "00:00", px(13), 0xDBFFFFFF, false);
        times.addView(heroNow);
        times.addView(new View(this), WallpaperPickerUi.lp(0, 1, 1f));
        heroDur = WallpaperPickerUi.text(this, "00:00", px(13), 0xDBFFFFFF, false);
        times.addView(heroDur);

        infoName = WallpaperPickerUi.text(this, "还没有选择文件", px(27), theme.text, true);
        infoName.setSingleLine(true);
        infoName.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams infoNameParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        infoNameParams.topMargin = px(15);
        body.addView(infoName, infoNameParams);

        infoSub = WallpaperPickerUi.text(this, "", px(18), theme.muted, false);
        infoSub.setSingleLine(true);
        infoSub.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams infoSubParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        infoSubParams.topMargin = px(6);
        body.addView(infoSub, infoSubParams);

        View divider = new View(this);
        divider.setBackgroundColor(theme.line);
        LinearLayout.LayoutParams dividerParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, Math.max(1, Math.round(scale)));
        dividerParams.setMargins(0, px(14), 0, px(14));
        body.addView(divider, dividerParams);

        LinearLayout specHead = WallpaperPickerUi.row(this);
        TextView specLabel = WallpaperPickerUi.text(this, "规格检查", px(15), theme.dim, true);
        specLabel.setLetterSpacing(0.13f);
        specHead.addView(specLabel);
        specHead.addView(new View(this), WallpaperPickerUi.lp(0, 1, 1f));
        specStateIcon = new WallpaperPickerIcon(this, WallpaperPickerIcon.CHECK, theme.accent);
        specHead.addView(specStateIcon, WallpaperPickerUi.lp(px(17), px(17)));
        specState = WallpaperPickerUi.text(this, "", px(16), theme.accent, true);
        LinearLayout.LayoutParams specStateParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        specStateParams.setMarginStart(px(5));
        specHead.addView(specState, specStateParams);
        body.addView(specHead, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        LinearLayout specs = WallpaperPickerUi.row(this);
        LinearLayout.LayoutParams specsParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        specsParams.topMargin = px(8);
        body.addView(specs, specsParams);
        String[] names = {"分辨率", "帧率", "编码"};
        TextView[] values = new TextView[3];
        for (int i = 0; i < names.length; i++) {
            LinearLayout cell = WallpaperPickerUi.column(this);
            cell.setBackground(WallpaperPickerUi.background(
                    theme.surface2, theme.line, Math.max(1f, scale), px(13)));
            cell.setPadding(px(12), px(9), px(12), px(9));
            TextView name = WallpaperPickerUi.text(this, names[i], px(14), theme.dim, false);
            cell.addView(name);
            TextView value = WallpaperPickerUi.text(this, "—", px(18), theme.text, true);
            value.setSingleLine(true);
            LinearLayout.LayoutParams valueParams = WallpaperPickerUi.lp(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            valueParams.topMargin = px(2);
            cell.addView(value, valueParams);
            values[i] = value;
            LinearLayout.LayoutParams cellParams = WallpaperPickerUi.lp(0,
                    ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
            if (i > 0) cellParams.setMarginStart(px(8));
            specs.addView(cell, cellParams);
            if (i == 0) { specAName = name; specAValue = value; }
            if (i == 1) { specBName = name; specBValue = value; }
            if (i == 2) { specCName = name; specCValue = value; }
        }

        LinearLayout rows = WallpaperPickerUi.column(this);
        LinearLayout.LayoutParams rowsParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rowsParams.topMargin = px(11);
        body.addView(rows, rowsParams);
        detailLoc = detailRow(rows, "位置");
        detailTime = detailRow(rows, "修改时间");

        LinearLayout note = WallpaperPickerUi.row(this);
        note.setBackground(WallpaperPickerUi.background(
                theme.surface2, theme.line, Math.max(1f, scale), px(14)));
        note.setPadding(px(13), px(10), px(13), px(10));
        note.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.VOLUME, theme.accent),
                WallpaperPickerUi.lp(px(20), px(20)));
        noteText = WallpaperPickerUi.text(this, "", px(16), theme.muted, false);
        noteText.setLineSpacing(px(3), 1f);
        LinearLayout.LayoutParams noteTextParams = WallpaperPickerUi.lp(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        noteTextParams.setMarginStart(px(10));
        note.addView(noteText, noteTextParams);
        LinearLayout.LayoutParams noteParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        noteParams.topMargin = px(11);
        body.addView(note, noteParams);

        body.addView(new View(this), WallpaperPickerUi.lp(0, 0, 1f));

        LinearLayout actions = WallpaperPickerUi.row(this);
        actions.addView(ghostButton("全屏预览", v -> openPreview(false)),
                WallpaperPickerUi.lp(px(158), px(58)));
        applyLabel = WallpaperPickerUi.text(this, "设为当前壁纸", px(21), theme.accentInk, true);
        WallpaperPickerIcon[] applyGlyph = new WallpaperPickerIcon[1];
        applyButton = primaryButton(applyLabel, WallpaperPickerIcon.CHECK,
                v -> applySelected(), applyGlyph);
        applyIcon = applyGlyph[0];
        LinearLayout.LayoutParams applyParams = WallpaperPickerUi.lp(0, px(58), 1f);
        applyParams.setMarginStart(px(10));
        actions.addView(applyButton, applyParams);
        body.addView(actions, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        inspectorIdle = buildInspectorIdle();
        panel.addView(inspectorIdle, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        return panel;
    }

    private View buildInspectorIdle() {
        LinearLayout idle = WallpaperPickerUi.column(this);
        idle.setGravity(Gravity.CENTER_HORIZONTAL);
        idle.setPadding(px(28), 0, px(28), px(24));

        FrameLayout icon = new FrameLayout(this);
        icon.setBackground(WallpaperPickerUi.background(
                theme.surface2, theme.line, Math.max(1f, scale), px(26)));
        icon.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.IMAGE, theme.dim),
                new FrameLayout.LayoutParams(px(38), px(38), Gravity.CENTER));
        LinearLayout.LayoutParams iconParams = WallpaperPickerUi.lp(px(86), px(86));
        iconParams.bottomMargin = px(18);
        idle.addView(icon, iconParams);
        idle.addView(WallpaperPickerUi.text(this, "还没有选择文件", px(23), theme.text, false));
        TextView copy = WallpaperPickerUi.text(this,
                "点选左侧网格里的图片或视频，\n这里会显示预览和播放规格。",
                px(17), theme.muted, false);
        copy.setGravity(Gravity.CENTER);
        copy.setLineSpacing(px(4), 1f);
        LinearLayout.LayoutParams copyParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        copyParams.topMargin = px(9);
        idle.addView(copy, copyParams);
        return idle;
    }

    private TextView detailRow(LinearLayout parent, String label) {
        LinearLayout row = WallpaperPickerUi.row(this);
        TextView name = WallpaperPickerUi.text(this, label, px(17), theme.dim, false);
        row.addView(name, WallpaperPickerUi.lp(px(88), ViewGroup.LayoutParams.WRAP_CONTENT));
        TextView value = WallpaperPickerUi.text(this, "—", px(17), theme.muted, false);
        value.setSingleLine(true);
        value.setEllipsize(TextUtils.TruncateAt.END);
        row.addView(value, WallpaperPickerUi.lp(0,
                ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        parent.addView(row, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(32)));
        return value;
    }

    private View buildPreviewOverlay() {
        previewOverlay = new FrameLayout(this);
        previewOverlay.setBackgroundColor(0x99030A0F);
        previewOverlay.setClickable(true);
        previewOverlay.setOnClickListener(v -> closePreview());
        previewOverlay.setVisibility(View.GONE);

        FrameLayout modal = new FrameLayout(this);
        modal.setBackground(WallpaperPickerUi.background(
                theme.surfaceStrong, theme.lineStrong, Math.max(1f, scale) * 1.5f, px(30)));
        modal.setPadding(px(20), px(20), px(20), px(20));
        modal.setClickable(true);
        FrameLayout.LayoutParams modalParams = new FrameLayout.LayoutParams(
                px(1360), px(852), Gravity.CENTER);
        previewOverlay.addView(modal, modalParams);

        LinearLayout content = WallpaperPickerUi.column(this);
        modal.addView(content, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        LinearLayout head = WallpaperPickerUi.row(this);
        head.addView(WallpaperPickerUi.text(this, "预览", px(25), theme.text, false));
        previewName = WallpaperPickerUi.text(this, "", px(19), theme.muted, false);
        LinearLayout.LayoutParams nameParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        nameParams.setMarginStart(px(14));
        head.addView(previewName, nameParams);
        head.addView(new View(this), WallpaperPickerUi.lp(0, 1, 1f));
        FrameLayout closeButton = new FrameLayout(this);
        closeButton.setBackground(WallpaperPickerUi.background(
                theme.surface2, theme.line, Math.max(1f, scale), px(14)));
        closeButton.setClickable(true);
        closeButton.setOnClickListener(v -> closePreview());
        closeButton.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.CLOSE, theme.text),
                new FrameLayout.LayoutParams(px(21), px(21), Gravity.CENTER));
        head.addView(closeButton, WallpaperPickerUi.lp(px(44), px(44)));
        content.addView(head, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(50)));

        FrameLayout stage = new FrameLayout(this);
        stage.setBackgroundColor(0xFF060B0F);
        WallpaperPickerUi.clipRounded(stage, px(20));
        LinearLayout.LayoutParams stageParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        stageParams.topMargin = px(12);
        content.addView(stage, stageParams);

        previewImage = new ImageView(this);
        previewImage.setScaleType(ImageView.ScaleType.FIT_CENTER);
        stage.addView(previewImage, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        previewVideo = new VideoView(this);
        previewVideo.setOnPreparedListener(player -> {
            player.setVolume(0f, 0f);
            player.setLooping(true);
            previewPrepared = true;
            if (previewPlaying) previewVideo.start();
        });
        stage.addView(previewVideo, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        previewPlayButton = new FrameLayout(this);
        ((FrameLayout) previewPlayButton).setBackground(WallpaperPickerUi.circle(
                0x86060E14, 0x8CFFFFFF, Math.max(2f, scale * 1.6f)));
        previewPlayIcon = new WallpaperPickerIcon(this, WallpaperPickerIcon.PLAY, 0xFFFFFFFF);
        ((FrameLayout) previewPlayButton).addView(previewPlayIcon,
                new FrameLayout.LayoutParams(px(36), px(36), Gravity.CENTER));
        previewPlayButton.setClickable(true);
        previewPlayButton.setOnClickListener(v -> togglePreviewPlayback());
        stage.addView(previewPlayButton, new FrameLayout.LayoutParams(
                px(88), px(88), Gravity.CENTER));

        LinearLayout controls = WallpaperPickerUi.column(this);
        previewControls = controls;
        FrameLayout.LayoutParams controlsParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM);
        controlsParams.setMargins(px(22), 0, px(22), px(18));
        stage.addView(controls, controlsParams);

        previewProgress = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        previewProgress.setMax(1000);
        previewProgress.setProgressTintList(android.content.res.ColorStateList.valueOf(theme.accent));
        previewProgress.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0x40FFFFFF));
        controls.addView(previewProgress, WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, px(5)));

        LinearLayout row = WallpaperPickerUi.row(this);
        LinearLayout.LayoutParams rowParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rowParams.topMargin = px(11);
        controls.addView(row, rowParams);

        FrameLayout play = new FrameLayout(this);
        play.setBackground(WallpaperPickerUi.background(0x1FFFFFFF, 0, 0, px(13)));
        play.setClickable(true);
        play.setOnClickListener(v -> togglePreviewPlayback());
        play.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.PAUSE, 0xFFF4FBFA),
                new FrameLayout.LayoutParams(px(21), px(21), Gravity.CENTER));
        row.addView(play, WallpaperPickerUi.lp(px(42), px(42)));

        previewTime = WallpaperPickerUi.text(this, "00:00 / 00:00", px(18), 0xFFF4FBFA, false);
        LinearLayout.LayoutParams timeParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        timeParams.setMarginStart(px(16));
        row.addView(previewTime, timeParams);

        previewMeta = WallpaperPickerUi.text(this, "", px(17), 0xADF4FBFA, false);
        LinearLayout.LayoutParams metaParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        metaParams.setMarginStart(px(20));
        row.addView(previewMeta, metaParams);

        row.addView(new View(this), WallpaperPickerUi.lp(0, 1, 1f));

        FrameLayout mute = new FrameLayout(this);
        mute.setBackground(WallpaperPickerUi.background(0x1FFFFFFF, 0, 0, px(13)));
        mute.addView(new WallpaperPickerIcon(this, WallpaperPickerIcon.VOLUME, 0xFFF4FBFA),
                new FrameLayout.LayoutParams(px(21), px(21), Gravity.CENTER));
        row.addView(mute, WallpaperPickerUi.lp(px(42), px(42)));

        previewCaption = WallpaperPickerUi.text(this, "", px(22), 0xFFF2FBFA, true);
        FrameLayout.LayoutParams captionParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM | Gravity.START);
        captionParams.setMargins(px(24), 0, 0, px(20));
        stage.addView(previewCaption, captionParams);
        return previewOverlay;
    }

    private View ghostButton(String label, View.OnClickListener listener) {
        TextView button = WallpaperPickerUi.text(this, label, px(21), theme.text, true);
        button.setGravity(Gravity.CENTER);
        button.setBackground(WallpaperPickerUi.background(
                theme.surface2, theme.lineStrong, Math.max(1f, scale), px(17)));
        button.setClickable(true);
        button.setOnClickListener(listener);
        return button;
    }

    private FrameLayout primaryButton(String label, String icon, View.OnClickListener listener) {
        return primaryButton(WallpaperPickerUi.text(this, label, px(21), theme.accentInk, true),
                icon, listener);
    }

    private FrameLayout primaryButton(TextView text, String icon, View.OnClickListener listener) {
        return primaryButton(text, icon, listener, null);
    }

    private FrameLayout primaryButton(TextView text, String icon, View.OnClickListener listener,
            WallpaperPickerIcon[] glyphOut) {
        FrameLayout button = new FrameLayout(this);
        button.setBackground(WallpaperPickerUi.background(theme.accent, 0, 0, px(17)));
        button.setClickable(true);
        button.setOnClickListener(listener);

        LinearLayout content = WallpaperPickerUi.row(this);
        content.setGravity(Gravity.CENTER);
        WallpaperPickerIcon glyph = new WallpaperPickerIcon(this, icon, theme.accentInk);
        content.addView(glyph, WallpaperPickerUi.lp(px(22), px(22)));
        if (glyphOut != null) glyphOut[0] = glyph;
        text.setSingleLine(true);
        text.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams textParams = WallpaperPickerUi.lp(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        textParams.setMarginStart(px(8));
        content.addView(text, textParams);
        button.addView(content, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER));
        return button;
    }

    @Override public void onRequestPermissionsResult(int request, String[] permissions, int[] grants) {
        super.onRequestPermissionsResult(request, permissions, grants);
        if (request != REQUEST_READ) return;
        if (grants.length > 0 && grants[0] == PackageManager.PERMISSION_GRANTED) {
            reloadMedia();
            return;
        }
        blocked = true;
        blockReason = "需要存储访问权限才能读取本机图片和视频";
        UniLog.w(LogTags.WALLPAPER, "未授予存储访问权限，无法选择壁纸");
        renderGrid();
        refreshChrome();
    }

    @Override public void onBackPressed() {
        if (previewOverlay != null && previewOverlay.getVisibility() == View.VISIBLE) {
            closePreview();
            return;
        }
        super.onBackPressed();
    }

    private void reloadMedia() {
        loading = true;
        final boolean canRead = checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE)
                == PackageManager.PERMISSION_GRANTED;
        if (canRead) {
            blocked = false;
            blockReason = "";
        }
        renderGrid();
        refreshChrome();
        final int ticket = ++renderTicket;
        mediaScanner.execute(() -> {
            List<WallpaperPickerMedia.Item> local = canRead
                    ? WallpaperPickerMedia.scanLocal() : java.util.Collections.emptyList();
            List<WallpaperPickerMedia.Item> transferred = WallpaperPickerMedia.transferred(this);
            main.post(() -> {
                if (isFinishing() || ticket != renderTicket) return;
                localItems.clear();
                localItems.addAll(local);
                transferredItems.clear();
                transferredItems.addAll(transferred);
                loading = false;
                reconcileSelection();
                renderGrid();
                refreshChrome();
                renderInspector();
            });
        });
    }

    private List<WallpaperPickerMedia.Item> visibleItems() {
        List<WallpaperPickerMedia.Item> sourceItems =
                source == SOURCE_TRANSFERRED ? transferredItems : localItems;
        List<WallpaperPickerMedia.Item> filtered = new ArrayList<>();
        for (WallpaperPickerMedia.Item item : sourceItems) {
            if (item.video == (filter == FILTER_VIDEO)) filtered.add(item);
        }
        return filtered;
    }

    private void renderGrid() {
        if (grid == null) return;
        grid.removeAllViews();
        cards.clear();
        List<WallpaperPickerMedia.Item> items = visibleItems();
        loadingLabel.setVisibility(loading && items.isEmpty() ? View.VISIBLE : View.GONE);
        gridScroll.setVisibility(items.isEmpty() ? View.GONE : View.VISIBLE);
        emptyState.setVisibility(items.isEmpty() && !loading ? View.VISIBLE : View.GONE);
        if (items.isEmpty()) {
            if (blocked && source == SOURCE_LOCAL) {
                emptyTitle.setText(tr("无法读取本机文件"));
                emptyBody.setText(tr(blockReason) + tr("，\n授权后会重新扫描。"));
            } else if (loading) {
                emptyTitle.setText(tr("正在扫描…"));
                emptyBody.setText("");
            } else {
                emptyTitle.setText(tr(source == SOURCE_TRANSFERRED && transferredItems.isEmpty()
                        ? "还没有传过文件" : "没有符合筛选的文件"));
                emptyBody.setText(tr(source == SOURCE_TRANSFERRED
                        ? "切换图片或视频筛选，也可以扫码传文件。"
                        : "换个筛选条件试试，或者用手机扫码把文件传到车机。"));
            }
        }

        for (int rowStart = 0; rowStart < items.size(); rowStart += 3) {
            LinearLayout row = WallpaperPickerUi.row(this);
            row.setGravity(Gravity.TOP);
            row.setPadding(0, 0, 0, px(14));
            for (int column = 0; column < 3; column++) {
                int index = rowStart + column;
                LinearLayout.LayoutParams slot = WallpaperPickerUi.lp(0,
                        ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
                if (column > 0) slot.setMarginStart(px(14));
                if (index >= items.size()) {
                    row.addView(new View(this), slot);
                    continue;
                }
                WallpaperPickerMedia.Item item = items.get(index);
                WallpaperPickerCard card = new WallpaperPickerCard(this, theme, scale, item,
                        v -> onCardPressed(item));
                card.mark(item == selected);
                card.setLayoutParams(slot);
                row.addView(card);
                cards.add(card);
                loadThumbnail(card, item);
            }
            grid.addView(row);
        }
        crumbCount.setText(tr(items.size() + " 项"));
    }

    private void onCardPressed(WallpaperPickerMedia.Item item) {
        long now = SystemClock.elapsedRealtime();
        boolean doubleTap = item == lastTapped && now - lastTap < 400;
        lastTap = now;
        lastTapped = item;
        selected = item;
        for (WallpaperPickerCard card : cards) card.mark(card.item() == item);
        renderInspector();
        if (doubleTap) openPreview(true);
    }

    private void loadThumbnail(final WallpaperPickerCard card, final WallpaperPickerMedia.Item item) {
        thumbs.execute(() -> {
            Bitmap bitmap = null;
            try {
                bitmap = WallpaperPickerMedia.thumbnail(this, item, px(320), px(180));
            } catch (Exception ignored) {
                // A broken frame leaves the placeholder color and still allows selection.
            }
            final Bitmap loaded = bitmap;
            main.post(() -> {
                if (isFinishing() || !cards.contains(card)) return;
                if (loaded != null) card.setThumbnail(loaded);
            });
        });
    }

    private void refreshChrome() {
        if (sidebarNav == null) return;
        List<WallpaperPickerMedia.Item> sourceItems =
                source == SOURCE_TRANSFERRED ? transferredItems : localItems;
        int sourceImages = 0;
        int sourceVideos = 0;
        for (WallpaperPickerMedia.Item item : sourceItems) {
            if (item.video) sourceVideos++;
            else sourceImages++;
        }
        int localImages = localItems.size() - countVideos(localItems);
        int localVideos = countVideos(localItems);
        int transferredCount = transferredItems.size() - countVideos(transferredItems);
        for (NavRow row : navRows) {
            boolean active = row.source == source
                    && (source == SOURCE_TRANSFERRED || row.filter == filter);
            row.row.setBackground(active
                    ? WallpaperPickerUi.background(theme.accentSoft, theme.accentLine,
                            Math.max(1f, scale), px(14))
                    : null);
            int ink = active ? theme.accent : theme.text;
            row.icon.setColor(active ? theme.accent : theme.muted);
            row.label.setTextColor(ink);
            row.label.setTypeface(android.graphics.Typeface.create("sans-serif",
                    active ? android.graphics.Typeface.BOLD : android.graphics.Typeface.NORMAL));
            row.count.setTextColor(active ? theme.accent : theme.dim);
            if (row.source < 0) {
                row.count.setText("\u203A");
                row.count.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, px(20));
            } else if (row.source == SOURCE_TRANSFERRED) {
                row.count.setText(String.valueOf(transferredCount));
            } else if (row.filter == FILTER_IMAGE) {
                row.count.setText(String.valueOf(localImages));
            } else if (row.filter == FILTER_VIDEO) {
                row.count.setText(String.valueOf(localVideos));
            } else {
                row.count.setText(String.valueOf(localImages));
            }
        }

        for (Pill pill : pills) {
            boolean active = pill.filter == filter;
            pill.row.setBackground(active
                    ? WallpaperPickerUi.background(theme.accentSoft, theme.accentLine,
                            Math.max(1f, scale), px(14))
                    : WallpaperPickerUi.background(0, theme.line, Math.max(1f, scale), px(14)));
            int ink = active ? theme.accent : theme.muted;
            pill.label.setTextColor(ink);
            pill.label.setTypeface(android.graphics.Typeface.create("sans-serif",
                    active ? android.graphics.Typeface.BOLD : android.graphics.Typeface.NORMAL));
            pill.count.setTextColor(active ? theme.accent : theme.dim);
            pill.count.setText(String.valueOf(pill.filter == FILTER_VIDEO ? sourceVideos : sourceImages));
        }

        if (crumbRoot != null) {
            crumbRoot.setText(tr(source == SOURCE_TRANSFERRED ? "车机文件" : "本机存储"));
        }
        if (crumbSep != null) {
            crumbSep.setVisibility(source == SOURCE_TRANSFERRED ? View.GONE : View.VISIBLE);
        }
        if (crumbLeaf != null) {
            crumbLeaf.setText(tr(source == SOURCE_TRANSFERRED
                    ? "已传文件"
                    : (filter == FILTER_IMAGE ? "图片" : (filter == FILTER_VIDEO ? "视频" : "全部文件"))));
        }
    }

    private void reconcileSelection() {
        List<WallpaperPickerMedia.Item> items = visibleItems();
        if (selected != null && items.contains(selected)) return;
        selected = items.isEmpty() ? null : items.get(0);
    }

    private static int countVideos(List<WallpaperPickerMedia.Item> items) {
        int videos = 0;
        for (WallpaperPickerMedia.Item item : items) {
            if (item.video) videos++;
        }
        return videos;
    }

    private void renderInspector() {
        if (inspectorBody == null) return;
        WallpaperPickerMedia.Item item = selected;
        boolean hasItem = item != null;
        inspectorBody.setVisibility(hasItem ? View.VISIBLE : View.GONE);
        inspectorIdle.setVisibility(hasItem ? View.GONE : View.VISIBLE);
        if (!hasItem) return;

        WallpaperPickerMedia.inspect(item);
        infoName.setText(item.name);
        heroTag.setText(tr(item.video ? "视频预览 · 静音" : "图片预览"));
        heroPlay.setVisibility(item.video ? View.VISIBLE : View.GONE);
        heroMeta.setVisibility(item.video ? View.VISIBLE : View.GONE);
        heroProgress.setProgress(0);
        heroNow.setText("00:00");
        heroDur.setText(item.video ? clock(item.durationMs) : "");
        loadHero(item);

        if (item.video) {
            infoSub.setText(item.resolutionLabel() + " · " + fpsLabel(item.fps) + " · "
                    + item.codec + " · " + Formatter.formatShortFileSize(this, item.bytes));
            specAName.setText(tr("分辨率"));
            specAValue.setText(item.width > 0 ? item.width + "×" + item.height : "—");
            specBName.setText(tr("帧率"));
            specBValue.setText(fpsLabel(item.fps));
            specCName.setText(tr("编码"));
            specCValue.setText(TextUtils.isEmpty(item.codec) ? "—" : item.codec);
        } else {
            infoSub.setText(item.resolutionLabel() + " · " + item.format + " · "
                    + Formatter.formatShortFileSize(this, item.bytes));
            specAName.setText(tr("分辨率"));
            specAValue.setText(item.width > 0 ? item.width + "×" + item.height : "—");
            specBName.setText(tr("格式"));
            specBValue.setText(TextUtils.isEmpty(item.format) ? "—" : item.format);
            specCName.setText(tr("比例"));
            specCValue.setText(item.ratioLabel());
        }

        boolean compliant = item.compliant();
        specStateIcon.setColor(compliant ? theme.accent : theme.danger);
        specStateIcon.invalidate();
        specState.setText(tr(compliant
                ? (item.video ? "符合播放要求" : "符合导入要求")
                : item.problem));
        specState.setTextColor(compliant ? theme.accent : theme.danger);

        detailLoc.setText(source == SOURCE_TRANSFERRED
                ? tr("已传文件")
                : tr(locationLabel(item.path)));
        detailTime.setText(timeLabel(item.modified));
        noteText.setText(tr(item.video
                ? "静音循环播放。进入设置或打开其他应用时自动暂停，返回桌面继续播放。"
                : "作为桌面壁纸。系统会按 16 : 9 自动铺满裁切，切换壁纸后随时可换回。"));

        applyLabel.setText(tr(item.video ? "设为视频壁纸" : "设为当前壁纸"));
        applyButton.setBackground(compliant
                ? WallpaperPickerUi.background(theme.accent, 0, 0, px(17))
                : WallpaperPickerUi.background(theme.surface2, theme.line,
                        Math.max(1f, scale), px(17)));
        applyLabel.setTextColor(compliant ? theme.accentInk : theme.dim);
        if (applyIcon != null) applyIcon.setColor(compliant ? theme.accentInk : theme.dim);
        applyButton.setAlpha(1f);
        applyButton.setEnabled(compliant);
        previewName.setText(item.name);
        previewTime.setText(item.video
                ? "00:00 / " + clock(item.durationMs) : "");
        previewMeta.setText(item.resolutionLabel() + " · "
                + Formatter.formatShortFileSize(this, item.bytes));
        previewCaption.setText(item.name + "\n" + item.resolutionLabel() + " · "
                + Formatter.formatShortFileSize(this, item.bytes));
        previewCaption.setVisibility(item.video ? View.GONE : View.VISIBLE);
        previewControls.setVisibility(item.video ? View.VISIBLE : View.GONE);
        previewPlayButton.setVisibility(item.video ? View.VISIBLE : View.GONE);
        if (!item.video) previewVideo.setVisibility(View.GONE);
        previewImage.setVisibility(item.video ? View.GONE : View.VISIBLE);
        loadPreviewImage(item);
        refreshCardDuration(item);
    }

    private void refreshCardDuration(WallpaperPickerMedia.Item item) {
        if (!item.video || item.durationMs <= 0) return;
        for (WallpaperPickerCard card : cards) {
            if (card.item() == item) card.setDuration(item.durationMs);
        }
    }

    private void loadHero(final WallpaperPickerMedia.Item item) {
        final int ticket = ++heroTicket;
        heroImage.setImageDrawable(null);
        thumbs.execute(() -> {
            Bitmap bitmap = null;
            try {
                bitmap = WallpaperPickerMedia.thumbnail(this, item, px(500), px(281));
            } catch (Exception ignored) {
                // Placeholder stays; the file can still be selected and applied.
            }
            final Bitmap loaded = bitmap;
            main.post(() -> {
                if (isFinishing() || ticket != heroTicket) return;
                if (loaded != null) heroImage.setImageBitmap(loaded);
            });
        });
    }

    private void loadPreviewImage(final WallpaperPickerMedia.Item item) {
        if (item.video) return;
        thumbs.execute(() -> {
            Bitmap bitmap = null;
            try {
                bitmap = WallpaperPickerMedia.thumbnail(this, item, px(1000), px(700));
            } catch (Exception ignored) {
                // The preview keeps the dark stage rather than showing a torn bitmap.
            }
            final Bitmap loaded = bitmap;
            main.post(() -> {
                if (isFinishing() || selected != item) return;
                if (loaded != null) previewImage.setImageBitmap(loaded);
            });
        });
    }

    private void openPreview(boolean autoplay) {
        if (selected == null || previewOverlay == null) return;
        WallpaperPickerMedia.Item item = selected;
        WallpaperPickerMedia.inspect(item);
        if (!item.compliant()) {
            Toast.makeText(this, tr(item.problem), Toast.LENGTH_SHORT).show();
            return;
        }
        previewItem = item;
        previewPrepared = false;
        previewPlaying = false;
        previewName.setText(item.name);
        previewOverlay.setVisibility(View.VISIBLE);
        previewOverlay.bringToFront();
        if (item.video) {
            previewImage.setVisibility(View.GONE);
            previewCaption.setVisibility(View.GONE);
            previewControls.setVisibility(View.VISIBLE);
            previewPlayButton.setVisibility(View.VISIBLE);
            previewVideo.setVisibility(View.VISIBLE);
            previewVideo.setVideoPath(item.playablePath());
            previewVideo.seekTo(1);
            previewPlaying = autoplay;
            updatePreviewChrome();
            if (autoplay) previewVideo.start();
        } else {
            previewVideo.setVisibility(View.GONE);
            previewImage.setVisibility(View.VISIBLE);
            previewCaption.setVisibility(View.VISIBLE);
            previewControls.setVisibility(View.GONE);
            previewPlayButton.setVisibility(View.GONE);
            previewTime.setText("");
        }
    }

    private void closePreview() {
        if (previewOverlay == null) return;
        main.removeCallbacks(previewTick);
        previewPlaying = false;
        previewPrepared = false;
        if (previewVideo != null) {
            try {
                previewVideo.stopPlayback();
            } catch (RuntimeException ignored) {
                // The surface may already be gone during activity teardown.
            }
            previewVideo.setVisibility(View.GONE);
        }
        previewOverlay.setVisibility(View.GONE);
        previewItem = null;
    }

    private void togglePreviewPlayback() {
        if (previewVideo == null || previewItem == null || !previewItem.video) return;
        previewPlaying = !previewPlaying;
        if (previewPlaying) {
            previewVideo.start();
        } else {
            previewVideo.pause();
        }
        updatePreviewChrome();
    }

    private void updatePreviewChrome() {
        boolean video = previewItem != null && previewItem.video;
        boolean playing = previewPlaying;
        previewPlayIcon.setIconKind(playing ? WallpaperPickerIcon.PAUSE : WallpaperPickerIcon.PLAY);
        previewPlayButton.setVisibility(video ? View.VISIBLE : View.GONE);
        previewControls.setVisibility(video ? View.VISIBLE : View.GONE);
        previewPlayButton.setAlpha(playing ? 0f : 1f);
        main.removeCallbacks(previewTick);
        if (playing) main.post(previewTick);
    }

    private void applySelected() {
        WallpaperPickerMedia.Item item = selected;
        if (item == null) return;
        WallpaperPickerMedia.inspect(item);
        if (!item.compliant()) {
            Toast.makeText(this, tr(item.problem), Toast.LENGTH_SHORT).show();
            return;
        }
        if (item.fromStore) {
            Map<String, Object> stored = new WallpaperMediaStore(this).findByPath(item.path);
            if (stored != null) {
                UniLog.done(LogTags.WALLPAPER, "wallpaper/import", "path", item.path, "stored", true);
                setResultOkay(stored);
                return;
            }
        }
        setResultOkayWithUri(item);
    }

    private void setResultOkay(Map<String, Object> stored) {
        Intent result = new Intent();
        Object path = stored.get("path");
        Object luminance = stored.get("luminance");
        Object name = stored.get("name");
        Object duration = stored.get("durationMs");
        if (path instanceof String) result.putExtra("wallpaperPath", (String) path);
        if (luminance instanceof Number) result.putExtra("wallpaperLuminance", ((Number) luminance).doubleValue());
        if (name instanceof String) result.putExtra("wallpaperName", (String) name);
        if (duration instanceof Number) result.putExtra("wallpaperDurationMs", ((Number) duration).longValue());
        setResult(RESULT_OK, result);
        finish();
    }

    private void setResultOkayWithUri(WallpaperPickerMedia.Item item) {
        UniLog.enter(LogTags.WALLPAPER, "wallpaper/import", "path", item.path, "bytes", item.bytes);
        Intent result = new Intent();
        result.putExtra("wallpaperPath", item.video ? item.playablePath() : item.path);
        result.putExtra("wallpaperName", item.name);
        if (item.video && item.durationMs > 0) {
            result.putExtra("wallpaperDurationMs", item.durationMs);
        }
        setResult(RESULT_OK, result);
        finish();
    }

    private static String clock(long millis) {
        long total = Math.max(0, millis / 1000);
        return String.format(Locale.ROOT, "%02d:%02d", total / 60, total % 60);
    }

    private static String fpsLabel(double fps) {
        if (fps <= 0) return "—";
        return String.format(Locale.ROOT, "%.0f fps", fps);
    }

    private static String parentFolder(String path) {
        File file = new File(path);
        File parent = file.getParentFile();
        if (parent == null) return "根目录";
        String name = parent.getName();
        if (TextUtils.isEmpty(name) || "/".equals(parent.getAbsolutePath())) return "根目录";
        if ("0".equals(name) || "emulated".equals(name)) return "本机存储";
        return name;
    }

    /** Keeps the breadcrumb to two levels, e.g. "本机存储 / Download". */
    private static String locationLabel(String path) {
        String leaf = parentFolder(path);
        if ("根目录".equals(leaf) || "本机存储".equals(leaf)) return "本机存储";
        return "本机存储 / " + leaf;
    }

    private static String timeLabel(long millis) {
        if (millis <= 0) return "—";
        Calendar now = Calendar.getInstance();
        Calendar stamp = Calendar.getInstance();
        stamp.setTimeInMillis(millis);
        boolean sameDay = now.get(Calendar.YEAR) == stamp.get(Calendar.YEAR)
                && now.get(Calendar.DAY_OF_YEAR) == stamp.get(Calendar.DAY_OF_YEAR);
        boolean english = "en".equalsIgnoreCase(Locale.getDefault().getLanguage());
        SimpleDateFormat format = new SimpleDateFormat(
                sameDay ? (english ? "Today HH:mm" : "今天 HH:mm") : "MM-dd HH:mm", Locale.ROOT);
        return format.format(new Date(millis));
    }

    private String tr(String source) {
        return UniCopy.t(this, source);
    }
}
