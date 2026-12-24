const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版预览库详情页和导入子页面的布局。
 * - 测试步骤:
 *   1. 预览漫画详情：和本地漫画详情同一套布局（大标题、数字行、详细信息侧栏），不显示手机顶栏。
 *   2. 预览视频详情：带 f-detail 外观，不显示手机顶栏。
 *   3. 「导入」默认打开文件夹同步，一次性导入排在最后；一次性导入还没有导入会话时不显示一排「-」；主按钮不横跨整行。
 *   4. TeleDrive：用桌面版页面标题，旧的标题块不出现。
 *   （另）来源只能查资料的预览漫画（如 E-Hentai）：不给阅读和导入，改成去来源站看。
 *   5. 独立的本地视频导入地址转到「导入」页，并切到视频。
 * - 历史变更:
 *   - 2026-12-14: 新增。
 *   - 2026-12-24: 加上只能查资料的来源。
 *   - 2026-12-19: 默认分栏改为文件夹同步，本地导入改名为一次性导入并放到最后。
 */
test.use({ viewport: { width: 1440, height: 900 } });

const PREVIEW_COMIC_ID = "CA910003";
const PREVIEW_VIDEO_ID = "VAREC9001";

test("preview comic detail uses the desktop detail layout", async ({ page }) => {
  // 种子数据里没有固定的预览漫画，详情接口直接给一份
  await page.route("**/api/v1/recommendation/detail**", (route) =>
    route.fulfill({
      json: {
        code: 200,
        msg: "ok",
        data: {
          id: PREVIEW_COMIC_ID,
          title: "Preview Desktop Layout",
          author: "Preview Author",
          desc: "",
          source: "preview",
          total_page: 3,
          current_page: 2,
          score: 4,
          tags: [],
          tag_ids: [],
          list_ids: [],
          is_deleted: false,
          is_favorited: false,
          cover_path: "/static/cover/CA/100001.png",
          preview_image_urls: [],
          preview_pages: [],
        },
      },
    })
  );
  await page.goto(`/recommendation/${PREVIEW_COMIC_ID}`);
  const root = page.locator(".recommendation-detail.f-detail");
  await expect(root.locator(".hero .title")).toBeVisible();
  await expect(root.locator(".van-nav-bar")).toBeHidden();
  await expect(root.locator(".stat-row .stat").first()).toBeVisible();
  await expect(root.locator(".read-button")).toBeVisible();
  await expect(root.locator(".detail-side .info-grid")).toContainText(PREVIEW_COMIC_ID);
  await expect(root.getByRole("button", { name: "导入本地库" })).toBeVisible();
});

test("preview comic from a lookup-only source links to the source site", async ({ page, context }) => {
  await context.route("https://e-hentai.org/**", (route) => route.fulfill({ contentType: "text/html", body: "ok" }));
  await page.route("**/api/v1/recommendation/detail**", (route) =>
    route.fulfill({
      json: {
        code: 200,
        msg: "ok",
        data: {
          id: "EH1_abc", title: "只有资料的作品", author: "作者", platform: "E-Hentai", source: "preview",
          total_page: 24, current_page: 1, tags: [], tag_ids: [], list_ids: [], preview_image_urls: [],
          cover_path: "/static/cover/CA/100001.png",
          can_read_online: false, source_page_url: "https://e-hentai.org/g/1/abc/", source_page_label: "E-Hentai",
        },
      },
    })
  );
  await page.goto("/recommendation/EH1_abc");
  const root = page.locator(".recommendation-detail");
  await expect(root).toContainText("不能在这里看，也不能导入本地库");
  await expect(root.getByRole("button", { name: "导入本地库" })).toHaveCount(0);
  if (process.env.E2E_SHOT_DIR) await page.screenshot({ path: `${process.env.E2E_SHOT_DIR}/eh-detail.png` });
  const popup = context.waitForEvent("page");
  await root.getByRole("button", { name: "去 E-Hentai 看" }).click();
  await expect(await popup).toHaveURL("https://e-hentai.org/g/1/abc/");
  await expect(page).toHaveURL(/recommendation\/EH1_abc$/);
});

test("preview video detail uses the desktop detail look", async ({ page }) => {
  await page.route("**/api/v1/video/recommendation/detail**", (route) =>
    route.fulfill({
      json: {
        code: 200,
        msg: "ok",
        data: {
          id: PREVIEW_VIDEO_ID,
          title: "Recommendation Seed Video",
          code: "REC-9001",
          actors: ["Actor Rec"],
          list_ids: [],
          tag_ids: [],
          tags: [],
          source: "preview",
          is_deleted: false,
          cover_path: "/static/cover/VA/900001.png",
          thumbnail_images: [],
        },
      },
    })
  );
  await page.goto(`/video-recommendation/${PREVIEW_VIDEO_ID}`);
  const root = page.locator(".video-detail.f-detail");
  await expect(root.locator(".video-title")).toHaveText("Recommendation Seed Video");
  await expect(root.locator(".van-nav-bar").first()).toBeHidden();
});

test("local import hides the empty session card and keeps the parse button compact", async ({ page }) => {
  await page.goto("/import");
  await expect(page.locator(".local-sync-page")).toBeVisible();
  const tabs = page.locator(".ic-pivot").getByRole("tab");
  await expect(tabs).toHaveText([/文件夹同步$/, /ID 导入$/, /一次性导入$/]);
  await tabs.last().click();
  await expect(page).toHaveURL(/\/import\?tab=local$/);
  const panel = page.locator(".comic-local-import-page");
  await expect(panel.locator(".source-card")).toBeVisible();
  await expect(panel.locator(".session-card")).toHaveCount(0);

  const parse = panel.locator(".source-card .f-btn--block").last();
  await expect(parse).toBeVisible();
  const [buttonBox, cardBox] = await Promise.all([parse.boundingBox(), panel.locator(".source-card").boundingBox()]);
  expect(buttonBox.width).toBeLessThan(cardBox.width / 2);
});

test("teledrive page uses the desktop page header", async ({ page }) => {
  await page.goto("/teledrive-import");
  const root = page.locator(".teledrive-page");
  await expect(root.locator(".f-page-head__title")).toHaveText("TeleDrive");
  await expect(root.locator(".topline")).toHaveCount(0);
  await expect(root.getByRole("button", { name: /刷新/ }).first()).toBeVisible();
});

test("standalone video import route opens the import page in video mode", async ({ page }) => {
  await page.goto("/video-local-import");
  await expect(page).toHaveURL(/\/import\?tab=local$/);
  await expect(page.locator(".video-local-import-page")).toBeVisible();
  await expect(page.locator(".van-nav-bar:visible")).toHaveCount(0);
});
