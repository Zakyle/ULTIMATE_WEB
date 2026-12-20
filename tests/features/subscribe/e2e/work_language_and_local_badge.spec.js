const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护订阅和预览库里漫画作品的语言、上传日期，以及「本地库」标签。
 * - 测试步骤:
 *   1. 预览库卡片显示语言、上传日期；本地库已有的带「本地库」标签，点它打开本地那本，多选时点它是选中。
 *   2. 预览漫画详情显示语言、上传时间和「本地库」入口。
 *   3. 作者作品页、订阅列表（桌面版和手机版）显示语言和上传日期；没有这些信息时照旧。
 * - 历史变更:
 *   - 2026-12-21: 新增。
 */
const ok = (data) => ({ json: { code: 200, msg: "成功", data } });
const LOCAL = { source: "local", id: "CA100001" };
const base = { author: "作者甲", cover_path: "", cover_url: "", total_page: 128, current_page: 1, tag_ids: [], list_ids: [], tags: [] };
const PREVIEWS = [
  { ...base, id: "EH1_0123456789", title: "已有的作品", language: "中文", date: "2026-05-20", library_presence: LOCAL },
  { ...base, id: "EH2_0123456789", title: "没有的作品", language: "西班牙语", date: "2025-11-03" },
  { ...base, id: "EH3_0123456789", title: "以前导入的" },
];
const WORKS = [
  { id: "1_0123456789", title: "已有的作品", author: "作者甲", platform: "EH", cover_url: "", language: "中文", date: "2026-05-20", library_presence: LOCAL, library_presences: [LOCAL] },
  { id: "2_0123456789", title: "旧缓存作品", author: "作者甲", platform: "EH", cover_url: "" },
];

async function mockApi(page) {
  await page.addInitScript(() => window.localStorage.setItem("app_mode", "comic"));
  await page.route("**/api/v1/recommendation/list**", (route) =>
    route.fulfill(ok({ items: PREVIEWS, page: 1, page_size: 24, total: 3, total_pages: 1, available_authors: [] }))
  );
  await page.route("**/api/v1/recommendation/detail**", (route) =>
    route.fulfill(ok({ ...PREVIEWS[0], desc: "", source: "preview", is_deleted: false, is_favorited: false, preview_image_urls: [], preview_pages: [] }))
  );
  await page.route("**/api/v1/author/list", (route) =>
    route.fulfill(ok([{ id: "a1", name: "作者甲", search_state: "ok", new_work_count: 0, last_work_title: "已有的作品", latest_work: WORKS[0], latest_work_platform: "EH" }]))
  );
  await page.route("**/api/v1/author/works/**", (route) => route.fulfill(ok({ works: WORKS, total: 2, has_more: false, search_state: "ok" })));
}

test.describe("desktop", () => {
  test.use({ viewport: { width: 1280, height: 800 } });

  test("preview cards show language, upload date and the local badge", async ({ page }) => {
    await mockApi(page);
    await page.goto("/preview");
    const card = (title) => page.locator(".media-card").filter({ hasText: title });
    const owned = card("已有的作品");
    await expect(owned).toContainText("中文");
    await expect(owned).toContainText("上传 2026-05-20");
    await expect(card("没有的作品")).toContainText("西班牙语");
    await expect(card("没有的作品").getByRole("button", { name: "本地库" })).toHaveCount(0);
    await expect(card("以前导入的")).not.toContainText("上传");
    await page.screenshot({ path: test.info().outputPath("preview.png") });

    await owned.getByRole("button", { name: "本地库" }).click();
    await expect(page).toHaveURL(/\/comic\/CA100001/);
  });

  test("preview detail shows language, upload date and a link to the local copy", async ({ page }) => {
    await mockApi(page);
    await page.goto("/recommendation/EH1_0123456789");
    const root = page.locator(".recommendation-detail");
    await expect(root.locator(".info-grid")).toContainText("2026-05-20");
    await expect(root.locator(".info-grid")).toContainText("中文");
    await page.screenshot({ path: test.info().outputPath("detail.png") });
    await root.getByRole("link", { name: "本地库", exact: true }).click();
    await expect(page).toHaveURL(/\/comic\/CA100001/);
  });

  test("subscription pages show language and upload date", async ({ page }) => {
    await mockApi(page);
    await page.goto("/subscribe");
    const sub = page.getByTestId("subscription-author-card");
    await expect(sub).toContainText("中文 · 上传 2026-05-20");
    await expect(sub.getByRole("button", { name: "已在本地库" })).toBeVisible();
    await page.screenshot({ path: test.info().outputPath("subscribe.png") });

    await page.goto(`/creator/${encodeURIComponent("作者甲")}`);
    const cards = page.locator(".cr-card");
    await expect(cards.first()).toContainText("中文 · 上传 2026-05-20");
    await expect(cards.first().getByRole("button", { name: "本地库" })).toBeVisible();
    await expect(cards.nth(1).locator(".cr-card__sub")).toHaveText("作者甲");
    await page.screenshot({ path: test.info().outputPath("creator.png") });
  });
});

test.describe("mobile", () => {
  test.use({ viewport: { width: 390, height: 844 }, hasTouch: true });

  test("mobile pages show the same information", async ({ page }) => {
    await mockApi(page);
    await page.goto("/subscribe");
    await expect(page.getByText("中文 · 上传 2026-05-20")).toBeVisible();
    await page.screenshot({ path: test.info().outputPath("m-subscribe.png") });
    await page.goto(`/creator/${encodeURIComponent("作者甲")}`);
    await expect(page.locator(".remote-result-card").first()).toContainText("中文 · 上传 2026-05-20");
    await page.screenshot({ path: test.info().outputPath("m-creator.png") });
    await page.goto("/preview");
    const card = page.locator(".media-card").filter({ hasText: "已有的作品" });
    await expect(card.getByRole("button", { name: "本地库" })).toBeVisible();
    await expect(card.getByText("中文", { exact: true })).toBeVisible();
    await page.screenshot({ path: test.info().outputPath("m-preview.png") });
  });
});
