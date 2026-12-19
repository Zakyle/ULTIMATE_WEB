const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面布局的左侧导航（展开 / 窄栏）、右侧滚动条和安卓平板的壁纸入口。
 * - 测试步骤:
 *   1. 展开和收成窄栏后，选中项都有底色和左侧指示条；窄栏里漫画 / 视频按钮不互相压住，收藏和历史还在。
 *   2. 右侧滚动条不占宽度，拖到底页面就到底，点中间跳到中间；内容不够一屏时不出现。
 *   3. 安卓平板上能选壁纸，状态栏颜色跟着壁纸，移除后恢复。
 * - 历史变更:
 *   - 2026-12-19: 新增。
 */
test.use({ viewport: { width: 1280, height: 800 } });

test("navigation looks the same expanded and collapsed", async ({ page }) => {
  await page.goto("/library");
  const nav = page.getByRole("navigation", { name: "主导航" });
  const active = nav.getByRole("link", { name: /本地库/ });
  const look = () => active.evaluate((el) => {
    const bar = getComputedStyle(el, "::before");
    return [getComputedStyle(el).backgroundColor, getComputedStyle(el).borderRadius, bar.backgroundColor, bar.width];
  });
  await expect(active).toHaveAttribute("aria-current", "page");
  const expanded = await look();

  await page.getByRole("button", { name: "收起导航" }).click();
  await expect(nav).toHaveClass(/is-rail/);
  expect(await look()).toEqual(expanded);
  const comic = await nav.getByRole("button", { name: /漫画/ }).boundingBox();
  const video = await nav.getByRole("button", { name: /视频/ }).boundingBox();
  expect(comic.height).toBeGreaterThanOrEqual(40);
  expect(video.y).toBeGreaterThanOrEqual(comic.y + comic.height);
  await expect(nav.getByRole("button", { name: "收藏" })).toBeVisible();
  await nav.getByRole("link", { name: /历史/ }).click();
  await expect(page).toHaveURL(/\/history$/);
  await expect(nav.getByRole("link", { name: /历史/ })).toHaveAttribute("aria-current", "page");
});

test("page scrollbar floats over the content and can be dragged", async ({ page }) => {
  await page.goto("/config");
  const bar = page.locator(".f-page-bar");
  await expect(bar).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.clientWidth)).toBe(1280);

  const maxScroll = await page.evaluate(() => document.documentElement.scrollHeight - innerHeight);
  const scrollY = () => page.evaluate(() => Math.round(scrollY));
  const thumb = page.locator(".f-page-bar__thumb");
  const box = await thumb.boundingBox();
  await page.mouse.move(box.x + box.width / 2, box.y + 20);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width / 2, 900, { steps: 5 });
  await page.mouse.up();
  await expect.poll(scrollY).toBeGreaterThanOrEqual(maxScroll - 2);
  await expect.poll(async () => { const b = await thumb.boundingBox(); return Math.round(b.y + b.height); }).toBe(800);

  // 滑块在最底下，点轨道最上面回到顶部
  await page.mouse.click(box.x + box.width / 2, 50);
  await expect.poll(scrollY).toBe(0);

  await page.setViewportSize({ width: 1280, height: 4000 });
  await expect(bar).toBeHidden();
});

test.describe("android tablet", () => {
  test.use({ viewport: { width: 1280, height: 800 }, screen: { width: 1280, height: 800 }, hasTouch: true });

  test("wallpaper works on the tablet and tints the status bar", async ({ page }) => {
    await page.addInitScript(() => {
      window.barColors = [];
      window.UltimateAndroid = { setTheme: (_mode, color) => window.barColors.push(color), info: () => "{}" };
    });
    await page.goto("/config");
    await expect(page.locator("html")).toHaveClass(/ui-touch/);
    const red = await page.evaluate(() => {
      const canvas = document.createElement("canvas");
      canvas.width = 64;
      canvas.height = 40;
      const ctx = canvas.getContext("2d");
      ctx.fillStyle = "#ff0000";
      ctx.fillRect(0, 0, 64, 40);
      return canvas.toDataURL("image/png").split(",")[1];
    });
    await page.getByLabel("选择壁纸图片").setInputFiles({ name: "red.png", mimeType: "image/png", buffer: Buffer.from(red, "base64") });
    await expect(page.locator("html")).toHaveClass(/has-wallpaper/);

    const redness = () => page.evaluate(() => {
      const color = window.barColors[window.barColors.length - 1] || "";
      return parseInt(color.slice(1, 3), 16) - parseInt(color.slice(3, 5), 16);
    });
    await page.evaluate(() => window.scrollTo(0, 0));
    await expect.poll(redness).toBeGreaterThan(40);

    await page.getByRole("button", { name: "移除壁纸" }).click();
    await page.evaluate(() => window.scrollTo(0, 0));
    await expect.poll(redness).toBeLessThan(10);
  });
});
