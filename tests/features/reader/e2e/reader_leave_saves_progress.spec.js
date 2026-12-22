const fs = require("fs");
const path = require("path");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护离开阅读器时的收尾：翻页后马上返回，最后一页的进度也要存上；不会拿空的漫画 ID 去请求。
 * - 测试步骤:
 *   1. 从本地库直接打开阅读器（首页「继续看」也是这样；返回后网址里没有漫画 ID），翻到第 3 页，不等自动保存就返回。
 *   2. 查漫画的阅读进度。
 * - 预期结果: 进度是第 3 页；没有带 undefined 的请求。
 * - 历史变更:
 *   - 2026-12-22: 新增。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const PNG_1X1_BASE64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII=";
const ROOT = path.join(__dirname, "../../../../tests/.runtime/e2e/sources/reader-leave-e2e");

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

test("leaving the reader right after turning pages keeps the last page", async ({ page, request }) => {
  const work = path.join(ROOT, "[作者L]", "离开阅读器E2E");
  fs.rmSync(ROOT, { recursive: true, force: true });
  fs.mkdirSync(work, { recursive: true });
  for (let i = 1; i <= 6; i += 1) fs.writeFileSync(path.join(work, `${i}.png`), Buffer.from(PNG_1X1_BASE64, "base64"));
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: "comic", path: ROOT });
  try {
    await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`);
    const comics = await api(request, "GET", "/comic/list");
    const comic = (Array.isArray(comics) ? comics : comics.items || comics.comics).find((item) => item.title === "离开阅读器E2E");
    const broken = [];
    page.on("request", (req) => { if (/=undefined|\/undefined/.test(req.url())) broken.push(req.url()); });
    await page.addInitScript(() => {
      window.localStorage.setItem("comic_config", JSON.stringify({ defaultPageMode: "left_right", singlePageBrowsing: true }));
    });
    await page.goto("/library");
    await expect(page.getByText("离开阅读器E2E").first()).toBeVisible();
    await page.evaluate((id) => {
      document.querySelector("#app").__vue_app__.config.globalProperties.$router.push(`/reader/${id}?page=1`);
    }, comic.id);
    await expect(page.locator('img.comic-image[data-page="1"]')).toBeVisible();
    await page.waitForTimeout(1200);
    await page.keyboard.press("ArrowRight");
    await page.waitForTimeout(350);
    await page.keyboard.press("ArrowRight");
    await page.waitForTimeout(150);
    await page.goBack();
    await expect(page).toHaveURL(/\/library/);
    await expect.poll(async () => (await api(request, "GET", `/comic/detail?comic_id=${encodeURIComponent(comic.id)}`)).current_page).toBe(3);
    expect(broken).toEqual([]);
  } finally {
    await request.delete(`${BACKEND_BASE_URL}/api/v1/local-library/watch/folders/${folder.id}`);
    fs.rmSync(ROOT, { recursive: true, force: true });
    const missing = await api(request, "GET", "/local-library/missing?content_type=comic&refresh=1");
    const ids = missing.items.filter((item) => item.location.includes("reader-leave-e2e")).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "comic", ids });
  }
});
