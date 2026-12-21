const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版全网搜索的结果选择和导入（底部命令栏，不弹手机版的「导入位置」面板）。
 * - 测试步骤:
 *   1. mock 远端漫画搜索和导入任务接口，搜索出两条结果。
 *   2. 点一张卡片：命令栏显示「已选 1 项」；Ctrl+A 全选后显示「已选 2 项」。
 *   3. 点「导入到预览库」：按 target=recommendation 创建导入任务，选择清空。
 * - 历史变更:
 *   - 2026-12-10: 新增桌面版全网搜索导入。
 */
test.use({ viewport: { width: 1280, height: 800 } });

test("desktop global search imports selected results from the command bar", async ({ page }) => {
  await page.addInitScript(() => window.localStorage.setItem("app_mode", "comic"));
  const importCalls = [];

  await page.route("**/api/v1/comic/search-third-party**", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({
        code: 200,
        msg: "ok",
        data: {
          results: [
            { id: "COMIC_ALPHA100001", title: "Remote Comic One", cover_path: "/static/default/default_cover.jpg", platform: "COMIC_ALPHA" },
            { id: "COMIC_ALPHA100002", title: "Remote Comic Two", cover_path: "/static/default/default_cover.jpg", platform: "COMIC_ALPHA" },
          ],
          page: 1,
          has_more: false,
          platform_info: { COMIC_ALPHA: { page: 1, total_pages: 1 } },
        },
      }),
    }),
  );
  await page.route("**/api/v1/comic/import/async**", async (route) => {
    if (route.request().method() === "POST") {
      importCalls.push(route.request().postDataJSON());
      return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify({ code: 200, msg: "ok", data: { task_id: "T1" } }) });
    }
    return route.continue();
  });

  await page.goto("/search");
  // 桌面版用标题栏的全网搜索框，页面里没有自己的搜索框
  await expect(page.locator(".search-page .van-search")).toHaveCount(0);
  const searchInput = page.getByRole("searchbox", { name: "全网搜索" });
  await searchInput.fill("remote");
  await searchInput.press("Enter");
  await expect(page.locator(".remote-result-card")).toHaveCount(2);
  await expect(page.locator(".floating-import-bar")).toHaveCount(0);

  const bar = page.locator(".f-cmdbar");
  await page.locator(".remote-result-card").first().click();
  await expect(bar).toContainText("已选 1 项");

  await page.locator(".search-content").click({ position: { x: 4, y: 4 } });
  await page.keyboard.press("Control+a");
  await expect(bar).toContainText("已选 2 项");

  await bar.getByRole("button", { name: "导入到预览库" }).click();
  await expect.poll(() => importCalls.length).toBeGreaterThan(0);
  expect(importCalls[0]).toMatchObject({ target: "recommendation", import_type: "by_list" });
  await expect(bar).toHaveCount(0);
  await expect(page.locator(".van-action-sheet")).toHaveCount(0);
});

test("results already in the library are marked and open the local copy", async ({ page }) => {
  await page.addInitScript(() => window.localStorage.setItem("app_mode", "comic"));
  await page.route("**/api/v1/comic/search-third-party**", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({
        code: 200,
        msg: "ok",
        data: {
          results: [
            {
              id: "COMIC_ALPHA100001", title: "Already Here", cover_path: "/static/default/default_cover.jpg", platform: "COMIC_ALPHA",
              library_presences: [{ source: "local", id: "CA100003" }, { source: "preview", id: "R1" }],
              library_presence: { source: "local", id: "CA100003" },
            },
            { id: "COMIC_ALPHA100002", title: "Not Yet", cover_path: "/static/default/default_cover.jpg", platform: "COMIC_ALPHA" },
          ],
          page: 1,
          has_more: false,
          platform_info: { COMIC_ALPHA: { page: 1, total_pages: 1 } },
        },
      }),
    }),
  );

  await page.goto("/search");
  const searchInput = page.getByRole("searchbox", { name: "全网搜索" });
  await searchInput.fill("remote");
  await searchInput.press("Enter");
  const cards = page.locator(".remote-result-card");
  await expect(cards).toHaveCount(2);
  await expect(cards.nth(0).locator(".presence-badge")).toHaveText(["本地库", "预览库"]);
  await expect(cards.nth(1).locator(".presence-badge")).toHaveCount(0);

  // 点标签是打开本地那本，不是选中卡片
  await cards.nth(0).locator(".presence-badge--local").click();
  await expect(page).toHaveURL(/\/comic\/CA100003$/);
});
