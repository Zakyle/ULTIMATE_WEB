const { test, expect } = require("../../../shared/e2e_helpers");

// 桌面版本地库：Fluent 搜索框、排序菜单、筛选对话框和条件标签、批量命令栏。
// 手机版（Vant）的同类断言见本目录下的其它 library_*.spec.js。
test.use({ viewport: { width: 1280, height: 900 } });

async function openComicLibrary(page) {
  await page.goto("/library");
  const comicTab = page.getByRole("button", { name: "漫画" }).first();
  if (await comicTab.isVisible().catch(() => false)) await comicTab.click();
  await expect(page.locator(".toolbar-search--desktop input")).toBeVisible();
  await expect(page.locator(".media-card").first()).toBeVisible();
}

test("desktop library search box filters live", async ({ page }) => {
  await openComicLibrary(page);
  await expect(page.locator(".toolbar-search.van-search")).toHaveCount(0);
  await page.locator(".toolbar-search--desktop input").fill("Alpha");
  await expect(page.locator(".media-card")).toHaveCount(1);
  await expect(page.locator(".media-card").first()).toContainText("E2E Comic Alpha");
  await page.locator(".toolbar-search--desktop input").press("Escape");
  await expect.poll(() => page.locator(".media-card").count()).toBeGreaterThan(1);
});

test("desktop library sort opens a menu and applies on click", async ({ page }) => {
  await openComicLibrary(page);
  await page.getByRole("button", { name: "排序" }).click();
  const menu = page.getByRole("menu");
  await expect(menu.getByRole("menuitem", { name: "我的评分最高" })).toBeVisible();
  const request = page.waitForRequest((req) => req.url().includes("sort_type=composite"));
  await menu.getByRole("menuitem", { name: "综合评分最高" }).click();
  await request;
  await expect(page.locator(".van-popup .sort-panel")).toHaveCount(0);

  // 恢复默认顺序，免得影响其它用例
  await page.getByRole("button", { name: "排序" }).click();
  await page.getByRole("menu").getByRole("menuitem", { name: "默认顺序" }).click();
});

test("desktop library filter dialog applies tags and shows removable chips", async ({ page }) => {
  await openComicLibrary(page);
  await page.getByRole("button", { name: "筛选" }).click();
  const dialog = page.getByRole("dialog", { name: "筛选" });
  await expect(dialog).toBeVisible();
  // 标签按钮里文字后面跟着数量（Action 7），取最里层那个
  await dialog.locator(".advanced-filter *").filter({ hasText: /^\s*Action\s*\d*\s*$/ }).last().click();
  await dialog.locator('[data-role="primary"]').click();
  await expect(dialog).toHaveCount(0);

  const chips = page.locator(".browse-chips .f-chip");
  await expect(chips).toHaveCount(1);
  await expect(chips.first()).toContainText("Action");
  await page.locator(".browse-chips").getByRole("button", { name: "全部清除" }).click();
  await expect(page.locator(".browse-chips")).toHaveCount(0);
});

test("desktop library batch mode uses the command bar", async ({ page }) => {
  await openComicLibrary(page);
  await page.getByRole("button", { name: "批量管理" }).click();
  const bar = page.locator(".f-cmdbar");
  await expect(bar).toBeVisible();
  await expect(bar).toContainText("已选 0 项");
  await expect(page.locator(".manage-bar")).toHaveCount(0);

  await page.locator(".media-card").first().click();
  await expect(bar).toContainText("已选 1 项");

  await page.getByRole("button", { name: "加入清单" }).click();
  const dialog = page.getByRole("dialog", { name: "加入清单" });
  await expect(dialog).toBeVisible();
  await expect(dialog.locator('[data-role="primary"]')).toBeDisabled();
  await dialog.locator('[data-role="close"]').click();
  await expect(dialog).toHaveCount(0);

  await bar.getByRole("button", { name: "批量处理" }).click();
  await expect(page.getByRole("menu")).toBeVisible();
  await page.keyboard.press("Escape");

  await page.keyboard.press("Escape");
  await expect(bar).toHaveCount(0);
});
