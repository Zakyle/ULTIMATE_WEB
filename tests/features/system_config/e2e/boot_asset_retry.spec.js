const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护启动时主样式 / 入口脚本加载失败后的自动补救，避免平板上打开 App 只剩没有排版的页面。
 * - 说明: 只有构建产物里才有独立的主样式文件，所以直接打开后端托管的构建页面，不走 Vite 开发服务器。
 * - 预期结果:
 *   1. 首页不预加载脚本（自签名证书下会挤掉主样式）。
 *   2. 主样式第一次失败后自动重新请求，页面有排版。
 *   3. 入口脚本第一次失败后自动刷新，页面正常显示。
 */
const BUILT_PAGE = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";

async function failFirst(page, pattern) {
  let hits = 0;
  await page.route(pattern, (route) => (++hits === 1 ? route.abort("failed") : route.continue()));
  return () => hits;
}

test.beforeEach(async ({ request }) => {
  const html = await (await request.get(`${BUILT_PAGE}/`)).text();
  test.skip(!html.includes("/assets/index-"), "没有前端构建产物");
  expect(html).not.toContain("modulepreload");
});

test("main stylesheet is requested again after a failed load", async ({ page }) => {
  const hits = await failFirst(page, /\/assets\/index-[\w-]+\.css$/);
  await page.goto(`${BUILT_PAGE}/`);
  await expect(page.locator("#app")).not.toBeEmpty();
  await expect.poll(hits).toBe(2);
  await expect
    .poll(() => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--surface-1").trim()))
    .not.toBe("");
});

test("page reloads itself when the entry script fails to load", async ({ page }) => {
  const html = await (await page.request.get(`${BUILT_PAGE}/`)).text();
  const entry = html.match(/<script type="module"[^>]*src="([^"]+)"/)[1];
  const hits = await failFirst(page, `**${entry}`);
  await page.goto(`${BUILT_PAGE}/`);
  await expect.poll(hits).toBe(2);
  await expect(page.locator("#app")).not.toBeEmpty();
});
