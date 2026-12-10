const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版阅读器的工具栏（顶部标题 / 章节 / 工具，底部进度条，目录侧栏）。
 * - 测试步骤:
 *   1. 详情页点「继续阅读」进阅读器，停在保存的进度。
 *   2. 按 M 呼出工具栏：顶部有标题和当前章节，底部显示页码。
 *   3. 目录侧栏点第 1 章跳到第 1 页；按 V 切换翻页方式。
 *   4. 旧的手机控制栏不出现。
 * - 历史变更:
 *   - 2026-12-10: 新增桌面版阅读器工具栏。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const COMIC_ID = "CA100003";
const TOTAL_PAGE = 5;

async function setComicProgress(page, comicId, currentPage) {
  const response = await page.request.put(`${BACKEND_BASE_URL}/api/v1/comic/progress`, {
    data: { comic_id: comicId, current_page: currentPage },
  });
  expect(response.ok()).toBeTruthy();
}

async function showToolbar(page) {
  await expect(page.locator(".reader-content")).toBeVisible();
  await expect(page.locator(".comic-image").first()).toBeVisible();
  const top = page.locator(".rdc-top");
  if (!(await top.isVisible().catch(() => false))) await page.keyboard.press("m");
  await expect(top).toBeVisible();
}

async function currentPageNo(page) {
  return Number((await page.locator(".rdc-bottom .rdc-page").first().textContent()) || 0);
}

test("comic detail continue reading opens reader at saved progress", async ({ page }) => {
  // 上一轮用例关闭阅读器时可能还有一次进度保存在路上，会把进度改回去；等按钮显示保存的页码再点
  const readButton = page.locator(".read-button");
  await expect(async () => {
    await setComicProgress(page, COMIC_ID, TOTAL_PAGE);
    await page.goto(`/comic/${COMIC_ID}`);
    await expect(readButton).toContainText(`第 ${TOTAL_PAGE} 页`, { timeout: 2000 });
  }).toPass({ timeout: 15000 });
  await readButton.click();

  await expect(page).toHaveURL(new RegExp(`/reader/${COMIC_ID}$`));
  await showToolbar(page);
  await expect.poll(() => currentPageNo(page)).toBe(TOTAL_PAGE);
  await expect(page.locator(".rdc-bottom .rdc-page").last()).toHaveText(String(TOTAL_PAGE));
});

test("desktop reader toolbar shows title, chapters and switches page mode", async ({ page }) => {
  await page.goto(`/reader/${COMIC_ID}?page=1`);
  await showToolbar(page);

  await expect(page.locator(".control-bar")).toHaveCount(0);
  await expect(page.locator(".reader-nav")).toHaveCount(0);
  await expect(page.locator(".rdc-title strong")).not.toHaveText("");

  const modeButton = page.getByRole("button", { name: "翻页方式" });
  const before = (await modeButton.textContent()).trim();
  await page.keyboard.press("v");
  await expect(modeButton).not.toHaveText(before);
  await page.keyboard.press("v");
  await expect(modeButton).toHaveText(before);

  const chaptersButton = page.getByRole("button", { name: "目录" });
  if (await chaptersButton.isVisible().catch(() => false)) {
    await page.keyboard.press("End");
    await chaptersButton.click();
    const pane = page.getByRole("dialog", { name: "目录" });
    await expect(pane).toBeVisible();
    await pane.locator(".rdc-chapter").first().click();
    await expect.poll(() => currentPageNo(page)).toBe(1);
    await page.keyboard.press("Escape");
    await expect(pane).toHaveCount(0);
  }

  await page.keyboard.press("t");
  await expect(page.getByRole("dialog", { name: "页面缩略图" })).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(page.getByRole("dialog", { name: "页面缩略图" })).toHaveCount(0);
});
