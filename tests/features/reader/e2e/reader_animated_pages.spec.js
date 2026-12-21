const fs = require("fs");
const path = require("path");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护漫画里的 GIF 动图页：能导入，平时只下第一帧静态图，看到那一页才下载并播放原动图。
 * - 测试步骤:
 *   1. 同步一个 8 页的文件夹，第 3、8 页是 GIF。
 *   2. 打开阅读器停在第 1 页：两张动图都显示静态图，没有请求原动图。
 *   3. 翻到第 3 页：换成原动图；第 8 页仍然没有下载。
 *   4. 翻回第 1 页：第 3 页换回静态图。
 * - 预期结果: 原动图只在当前页（电脑上加前后各一页）下载和显示；再往后一页（这里是第 3 页）只发「提前下」请求，
 *   电脑没转好 WebP 时回 204，不下原图。
 * - 历史变更:
 *   - 2026-12-19: 新增。
 *   - 2026-12-22: 提前下后面的动图。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const PNG_1X1_BASE64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII=";
// 300×420，红、蓝两帧
const GIF_BASE64 =
  "R0lGODlhLAGkAYcAAP8AAAAA/wAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAALAGkAQAI/wABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqTJkyhTqlzJsqXLlzBjypxJs6bNmzhz6tzJs6fPn0CDCh1KtKjRo0iTKl3KtKnTp1CjSp1KtarVq1izat3KtavXr2DDih1LtqzZs2jTql3Ltq3bt3Djyp1Lt67du3jz6t3Lt6/fv4ADCx5MuLDhw4gTK17MuLHjx5AjS55MubLly5gza97MubPnz6BDix5NurTp06hTq17NurXr17Bjy55Nu7bt27hz697Nu7fv38CDCx9OvLjx48iTK1/OvLnz59CjS59Ovbr169iza9/Ovbv37+DDi/8fT768+fPo06tfz769+/fw48ufT7++/fv48+vfz7+///8ABijggAQWaOCBCCao4IIMNujggxBGKOGEFFZo4YUYZqjhhhx26OGHIIYo4ogklmjiiSimqOKKLLbo4oswxijjjDTWaOONOOao44489ujjj0AGKeSQRBZp5JFIJqnkkkw26eSTUEYp5ZRUVmnllVhmqeWWXHbp5ZdghinmmGSWaeaZaKap5ppstunmm3DGKeecdNZp55145qnnnnz26eefgAYq6KCEFmrooYgmquiijDbq6KOQRirppJRWaumlmGaq6aacdurpp6CGKuqopJZq6qmopqrqqqy26uqrsMZYKuustNZq66245qrrrrz26uuvwAYr7LDEFmvsscgmq+yyzDbr7LPQRivttNRWa+212Gar7bbcduvtt+CGK+645JZr7rnopqvuuuy26+678MYr77z01ptfQAAh+QQACgAAACwAAAAALAGkAYf/AAAAAP8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAI/wADCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqTJkyhTqlzJsqXLlzBjypxJs6bNmzhz6tzJs6fPn0CDCh1KtKjRo0iTKl3KtKnTp1CjSp1KtarVq1izat3KtavXr2DDih1LtqzZs2jTql3Ltq3bt3Djyp1Lt67du3jz6t3Lt6/fv4ADCx5MuLDhw4gTK17MuLHjx5AjS55MubLly5gza97MubPnz6BDix5NurTp06hTq17NurXr17Bjy55Nu7bt27hz697Nu7fv38CDCx9OvLjx48iTK1/OvLnz59CjS59Ovbr169iza9/Ovbv37+DDi/8fT768+fPo06tfz769+/fw48ufT7++/fv48+vfz7+///8ABijggAQWaOCBCCao4IIMNujggxBGKOGEFFZo4YUYZqjhhhx26OGHIIYo4ogklmjiiSimqOKKLLbo4oswxijjjDTWaOONOOao44489ujjj0AGKeSQRBZp5JFIJqnkkkw26eSTUEYp5ZRUVmnllVhmqeWWXHbp5ZdghinmmGSWaeaZaKap5ppstunmm3DGKeecdNZp55145qnnnnz26eefgAYq6KCEFmrooYgmquiijDbq6KOQRirppJRWaumlmGaq6aacdurpp6CGKuqopJZq6qmopqrqqqy26uqrsMZYKuustNZq66245qrrrrz26uuvwAYr7LDEFmvsscgmq+yyzDbr7LPQRivttNRWa+212Gar7bbcduvtt+CGK+645JZr7rnopqvuuuy26+678MYr77z01ptfQAA7";
const ROOT = path.join(__dirname, "../../../../tests/.runtime/e2e/sources/animated-pages-e2e");

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

test("gif pages play only while they are being read", async ({ page, request }) => {
  const work = path.join(ROOT, "[作者G]", "动图作品E2E");
  fs.rmSync(ROOT, { recursive: true, force: true });
  fs.mkdirSync(work, { recursive: true });
  for (let i = 1; i <= 8; i += 1) {
    const gif = i === 3 || i === 8;
    fs.writeFileSync(path.join(work, `${i}.${gif ? "gif" : "png"}`), Buffer.from(gif ? GIF_BASE64 : PNG_1X1_BASE64, "base64"));
  }
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: "comic", path: ROOT });
  try {
    expect((await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`)).imported).toBe(1);
    const comics = await api(request, "GET", "/comic/list");
    const comic = (Array.isArray(comics) ? comics : comics.items || comics.comics).find((item) => item.title === "动图作品E2E");
    expect(comic.total_page).toBe(8);

    const animated = [];
    const prefetched = [];
    const accepts = [];
    page.on("request", (req) => {
      if (req.url().includes("/comic/image?") && req.url().includes("anim=1")) {
        const params = new URL(req.url()).searchParams;
        (params.get("prefetch") ? prefetched : animated).push(params.get("page_num"));
        accepts.push(req.headers().accept || "");
      }
    });
    await page.addInitScript(() => {
      window.localStorage.setItem("comic_config", JSON.stringify({ defaultPageMode: "left_right", singlePageBrowsing: true }));
    });
    await page.goto(`/reader/${comic.id}?page=1`);
    const src = (n) => page.locator(`img.comic-image[data-page="${n}"]`).getAttribute("src").then((value) => value || "");

    await expect.poll(() => src(3)).toContain("page_num=3&v=");
    await page.waitForTimeout(600);
    expect(animated).toEqual([]);
    // 电脑上看第 1 页时提前问第 3 页：这么小的动图不转 WebP，回 204，不下原图
    expect(prefetched).toEqual(["3"]);
    const early = await request.get(
      `${BACKEND_BASE_URL}/api/v1/comic/image?comic_id=${encodeURIComponent(comic.id)}&page_num=3&anim=1&prefetch=1`,
      { headers: { Accept: "image/webp,image/*;q=0.9,*/*;q=0.5" } }
    );
    expect(early.status()).toBe(204);

    // 静态图和原动图大小一样，换的时候版面不动
    const natural = () => page.locator('img.comic-image[data-page="3"]').evaluate((img) => [img.naturalWidth, img.naturalHeight]);
    await page.keyboard.press("ArrowRight");
    await page.keyboard.press("ArrowRight");
    await expect.poll(() => src(3)).toContain("blob:");
    await expect.poll(natural).toEqual([300, 420]);
    expect(animated).toEqual(["3"]);
    // 说明能显示 WebP：电脑把大动图转成 WebP 后给小得多的文件
    expect(accepts[0]).toContain("image/webp");
    // 画面真的在动
    const image = page.locator('img.comic-image[data-page="3"]');
    const first = await image.screenshot();
    await expect.poll(async () => (await image.screenshot()).equals(first)).toBe(false);

    await page.keyboard.press("ArrowLeft");
    await page.keyboard.press("ArrowLeft");
    await expect.poll(() => src(3)).toContain("page_num=3&v=");
    await expect.poll(natural).toEqual([300, 420]);
  } finally {
    await api(request, "DELETE", `/local-library/watch/folders/${folder.id}`);
    fs.rmSync(ROOT, { recursive: true, force: true });
    const missing = await api(request, "GET", "/local-library/missing?content_type=comic&refresh=1");
    const ids = missing.items.filter((item) => item.location.includes("animated-pages-e2e")).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "comic", ids });
  }
});
