const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版阅读器的工具栏（顶部标题 / 章节 / 工具，底部进度条，目录侧栏）。
 * - 测试步骤:
 *   1. 详情页点「继续阅读」进阅读器，停在保存的进度。
 *   2. 按 M 呼出工具栏：顶部有标题和当前章节，底部显示页码。
 *   3. 目录侧栏点第 1 章跳到第 1 页；按 V 切换翻页方式。
 *   4. 旧的手机控制栏不出现。
 *   5. 设置页的翻页区域选项只在起作用时显示，反向后点右侧是上一页；平板上一直显示。
 *   6. 上下模式的「左右留白」在适应屏幕 / 适应宽度、连续 / 单页下都按比例收窄画面。
 * - 历史变更:
 *   - 2026-12-10: 新增桌面版阅读器工具栏。
 *   - 2026-12-16: 读完的漫画按钮变成「重新阅读」，从第 1 页打开；继续阅读改用中间页验证。
 *   - 2026-12-19: 没开「鼠标单击也按区域翻页」时隐藏翻页区域选项。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const COMIC_ID = "CA100003";
const TOTAL_PAGE = 5;
const MIDDLE_PAGE = 3;

// 已读的漫画进度是锁住的，写进度前先改成在读
async function setReadingStatus(page, comicId, status) {
  const response = await page.request.put(`${BACKEND_BASE_URL}/api/v1/comic/reading-status`, {
    data: { comic_id: comicId, status },
  });
  expect(response.ok()).toBeTruthy();
}

async function setComicProgress(page, comicId, currentPage) {
  await setReadingStatus(page, comicId, "reading");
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
  // 测试图片每页只有 400 像素高，窗口太高的话正中间会落到下一页，页码就不是停的那一页
  await page.setViewportSize({ width: 1280, height: 600 });
  // 上一轮用例关闭阅读器时可能还有一次进度保存在路上，会把进度改回去；等按钮显示保存的页码再点
  const readButton = page.locator(".read-button");
  await expect(async () => {
    await setComicProgress(page, COMIC_ID, MIDDLE_PAGE);
    await page.goto(`/comic/${COMIC_ID}`);
    await expect(readButton).toContainText(`继续阅读 · 第 ${MIDDLE_PAGE} 页`, { timeout: 2000 });
  }).toPass({ timeout: 15000 });
  await readButton.click();

  await expect(page).toHaveURL(new RegExp(`/reader/${COMIC_ID}$`));
  await showToolbar(page);
  await expect.poll(() => currentPageNo(page)).toBe(MIDDLE_PAGE);
  await expect(page.locator(".rdc-bottom .rdc-page").last()).toHaveText(String(TOTAL_PAGE));
});

test("finished comic offers reading again from page one", async ({ page }) => {
  const readButton = page.locator(".read-button");
  await expect(async () => {
    await setReadingStatus(page, COMIC_ID, "read");
    await page.goto(`/comic/${COMIC_ID}`);
    await expect(readButton).toHaveText(/重新阅读/, { timeout: 2000 });
  }).toPass({ timeout: 15000 });
  await readButton.click();

  await expect(page).toHaveURL(new RegExp(`/reader/${COMIC_ID}\\?page=1$`));
  await showToolbar(page);
  await expect.poll(() => currentPageNo(page)).toBe(1);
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

test("tap zone options only show when they take effect", async ({ page, browser, baseURL }) => {
  // 测试图片很矮，翻回第 1 页后窗口正中间会落在第 2 页上，停稳后页码变成 2；换成正常比例的高图
  await page.route("**/api/v1/comic/image?**", (route) =>
    route.fulfill({
      contentType: "image/svg+xml",
      body: '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="1800"><rect width="1200" height="1800" fill="teal"/></svg>',
    }),
  );
  await page.goto("/config?tab=comic");
  const clickTurn = page.locator('[data-pref="clickTurn"]');
  const tapZone = page.locator('[data-pref="tapZone"]');
  const tapInvert = page.locator('[data-pref="tapInvert"]');
  await expect(clickTurn).toBeVisible();
  await expect(tapZone).toHaveCount(0);
  await expect(tapInvert).toHaveCount(0);

  await clickTurn.locator(".f-toggle").click();
  await expect(tapZone).toBeVisible();
  await tapInvert.locator(".f-toggle").click();

  // 反向后：点左侧是下一页，点右侧是上一页
  await page.goto(`/reader/${COMIC_ID}?page=1`);
  await showToolbar(page);
  await page.keyboard.press("m");
  await expect(page.locator(".rdc-top")).toBeHidden();
  const pageNo = page.locator(".reader-page-no");
  await expect(pageNo).toContainText(`1 / ${TOTAL_PAGE}`);
  const y = 400;
  await page.mouse.click(1280 * 0.28, y);
  await expect(pageNo).toContainText(`2 / ${TOTAL_PAGE}`);
  await page.mouse.click(1280 * 0.72, y);
  await expect(pageNo).toContainText(`1 / ${TOTAL_PAGE}`);

  const context = await browser.newContext({
    baseURL,
    viewport: { width: 1280, height: 800 },
    hasTouch: true,
    isMobile: true,
    userAgent: "Mozilla/5.0 (Linux; Android 14; Tablet) AppleWebKit/537.36 Chrome/130.0 Safari/537.36",
  });
  const tablet = await context.newPage();
  await tablet.goto("/config?tab=comic");
  await expect(tablet.locator('[data-pref="clickTurn"]')).toBeVisible();
  await expect(tablet.locator('[data-pref="tapZone"]')).toBeVisible();
  await expect(tablet.locator('[data-pref="tapInvert"]')).toBeVisible();
  await context.close();
});

test("side padding narrows pages in every up-down layout", async ({ page }) => {
  // 换成 1200×1800 的图：比窗口高，宽度又小于窗口，和常见的漫画页一样
  await page.route("**/api/v1/comic/image?**", (route) =>
    route.fulfill({
      contentType: "image/svg+xml",
      body: '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="1800"><rect width="1200" height="1800" fill="teal"/></svg>',
    }),
  );
  await page.route("**/api/v1/comic/page_dims?**", (route) => route.fulfill({ json: { code: 200, msg: "", data: { dims: [] } } }));

  const measure = async (singlePage, prefs) => {
    await page.addInitScript(
      ([single, value]) => {
        window.localStorage.setItem("comic_config", JSON.stringify({ defaultPageMode: "up_down", singlePageBrowsing: single }));
        window.localStorage.setItem("ultimate.reader.prefs", JSON.stringify(value));
      },
      [singlePage, prefs],
    );
    await page.goto(`/reader/${COMIC_ID}?page=1`);
    const image = page.locator(".up-down-mode .comic-image").first();
    await expect.poll(() => image.evaluate((img) => img.naturalWidth)).toBe(1200);
    return image.evaluate((img) => [img.clientWidth, img.clientHeight]);
  };

  for (const singlePage of [false, true]) {
    for (const prefs of [{ fit: "screen" }, { fit: "width" }, { fit: "width", stretch: true }]) {
      const [width, height] = await measure(singlePage, { ...prefs, sidePadding: 0 });
      const [narrowWidth, narrowHeight] = await measure(singlePage, { ...prefs, sidePadding: 10 });
      const label = JSON.stringify({ singlePage, ...prefs });
      expect(Math.abs(narrowWidth - width * 0.8), label).toBeLessThanOrEqual(2);
      expect(Math.abs(narrowHeight - height * 0.8), label).toBeLessThanOrEqual(2);
    }
  }
});
