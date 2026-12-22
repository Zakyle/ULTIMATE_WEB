const fs = require("fs");
const path = require("path");
const zlib = require("zlib");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护「读完确认」和阅读状态：确认后变已读、进度锁住；手动改成在读 / 未读才解开；桌面版编辑窗口能改状态。
 * - 测试步骤:
 *   1. 读到最后一页，等提示出现；翻回去提示收起；再翻到最后点「读完了」。
 *   2. 重新打开翻几页，查进度；详情页标签改成在读，再翻页查进度。
 *   3. 答「还没有」后这次不再问。
 *   4. 编辑窗口里改作者和阅读状态，保存。
 *   5. 本地库右键菜单改状态；手机上下滚动到底弹提示，详情页点标签改回未读。
 *   6. 预览库：没下完时翻到最后不问，下完了才问；编辑窗口保存作者和状态。
 * - 预期结果: 已读时进度一直是最后一页，不再弹提示；改成在读后进度跟着变；编辑结果存进后端。
 * - 历史变更:
 *   - 2026-12-22: 新增。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const ROOT = path.join(__dirname, "../../../../tests/.runtime/e2e/sources/reader-done-e2e");
const TITLE = "读完确认E2E";
const SHOTS = process.env.E2E_SHOT_DIR || "";

/** 纯灰的 PNG，要有正常尺寸：太小的图上下滚动时一屏就放完了 */
function grayPng(width, height, gray) {
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length, 0);
    body.copy(out, 4);
    out.writeUInt32BE(zlib.crc32(body), body.length + 4);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(width, 0);
  head.writeUInt32BE(height, 4);
  head[8] = 8;
  const row = Buffer.concat([Buffer.from([0]), Buffer.alloc(width, gray)]);
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk("IHDR", head),
    chunk("IDAT", zlib.deflateSync(Buffer.concat(Array(height).fill(row)))),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

async function shot(page, name) {
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${name}.png`) });
}

/** 导入一本 pages 页的测试漫画，跑完清掉 */
async function withComic(request, name, pages, run) {
  const root = path.join(ROOT, name);
  const work = path.join(root, "[作者D]", name);
  fs.rmSync(root, { recursive: true, force: true });
  fs.mkdirSync(work, { recursive: true });
  for (let i = 1; i <= pages; i += 1) fs.writeFileSync(path.join(work, `${i}.png`), grayPng(600, 900, 60 + i * 20));
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: "comic", path: root });
  try {
    await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`);
    const comics = await api(request, "GET", "/comic/list");
    const comic = (Array.isArray(comics) ? comics : comics.items || comics.comics).find((item) => item.title === name);
    const detail = () => api(request, "GET", `/comic/detail?comic_id=${encodeURIComponent(comic.id)}`);
    const state = async () => {
      const data = await detail();
      return `${data.reading_status}:${data.current_page}`;
    };
    await run({ comic, detail, state });
  } finally {
    await request.delete(`${BACKEND_BASE_URL}/api/v1/local-library/watch/folders/${folder.id}`);
    fs.rmSync(root, { recursive: true, force: true });
    const missing = await api(request, "GET", "/local-library/missing?content_type=comic&refresh=1");
    const ids = missing.items.filter((item) => item.location.includes("reader-done-e2e")).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "comic", ids });
  }
}

test("confirming the last page marks the comic read and locks progress", async ({ page, request }) => {
  test.setTimeout(90000);
  await withComic(request, TITLE, 3, async ({ comic, detail, state }) => {
    const prompt = page.getByRole("dialog", { name: "读完确认" });
    const openReader = async (n) => {
      await page.goto(`/reader/${comic.id}?page=${n}`);
      await expect(page.locator(`img.comic-image[data-page="${n}"]`)).toBeVisible();
      await page.waitForTimeout(1200);
    };
    const turn = async (key) => {
      await page.keyboard.press(key);
      await page.waitForTimeout(400);
    };
    await page.addInitScript(() => {
      window.localStorage.setItem("comic_config", JSON.stringify({ defaultPageMode: "left_right", singlePageBrowsing: true }));
    });

    // 1. 到最后一页才问，翻回去收起；没确认前是在读
    await openReader(1);
    await expect(prompt).toHaveCount(0);
    await turn("ArrowRight");
    await turn("ArrowRight");
    await expect(prompt).toBeVisible();
    await shot(page, "prompt");
    await expect.poll(state).toBe("reading:3");
    await turn("ArrowLeft");
    await expect(prompt).toHaveCount(0);
    await turn("ArrowRight");
    await prompt.getByRole("button", { name: "读完了" }).click();
    await expect(prompt).toHaveCount(0);
    await expect.poll(state).toBe("read:3");

    // 2. 已读：重看不改进度，也不再问
    await openReader(1);
    await turn("ArrowRight");
    await page.waitForTimeout(1500);
    expect(await state()).toBe("read:3");
    await turn("ArrowRight");
    await page.waitForTimeout(2500);
    await expect(prompt).toHaveCount(0);
    expect(await state()).toBe("read:3");

    // 详情页点标签改成在读，进度又跟着走
    await page.goto(`/comic/${comic.id}`);
    const chip = page.locator(".reading-status-chip");
    await expect(chip).toContainText("已读");
    await chip.click();
    await page.waitForTimeout(300);
    await shot(page, "chip-menu");
    await page.getByRole("menuitem", { name: "在读" }).click();
    await expect(chip).toContainText("在读");
    await openReader(1);
    await turn("ArrowRight");
    await expect.poll(state).toBe("reading:2");

    // 3. 答「还没有」，这次不再问
    await turn("ArrowRight");
    await prompt.getByRole("button", { name: "还没有" }).click();
    await turn("ArrowRight");
    await page.waitForTimeout(2500);
    await expect(prompt).toHaveCount(0);
    await expect.poll(state).toBe("reading:3");

    // 4. 编辑窗口
    await page.goto(`/comic/${comic.id}`);
    await page.getByTitle("编辑信息").click();
    const dialog = page.getByRole("dialog", { name: "编辑漫画信息" });
    await expect(dialog).toBeVisible();
    await page.waitForTimeout(400);
    await shot(page, "edit-light");
    if (SHOTS) {
      await page.evaluate(() => { document.documentElement.dataset.theme = "dark"; });
      await page.waitForTimeout(300);
      await shot(page, "edit-dark");
    }
    await dialog.getByLabel("作者", { exact: true }).fill("新作者");
    await dialog.getByRole("radio", { name: "未读" }).click();
    await dialog.getByRole("button", { name: "保存" }).click();
    await expect(dialog).toHaveCount(0);
    await expect.poll(state).toBe("unread:1");
    expect((await detail()).author).toBe("新作者");
    await expect(chip).toContainText("未读");
  });
});

test("scrolling to the end asks on phones and the library menu changes the status", async ({ page, request }) => {
  test.setTimeout(60000);
  const name = "滚动读完E2E";
  await withComic(request, name, 6, async ({ comic, state }) => {
    // 桌面版：右键菜单改成在读，按状态筛选跟着变
    await page.goto("/library");
    await page.getByText(name).first().click({ button: "right" });
    await page.getByRole("menuitem", { name: "阅读状态" }).hover();
    await page.getByRole("menuitem", { name: "在读" }).click();
    await expect.poll(state).toBe("reading:1");
    const filtered = await api(request, "GET", "/comic/list?paginate=1&page=1&page_size=50&reading_status=reading");
    expect(filtered.items.map((item) => item.id)).toContain(comic.id);

    // 手机：上下滚动，滚到底才问
    await page.setViewportSize({ width: 390, height: 780 });
    await page.addInitScript(() => {
      window.localStorage.setItem("comic_config", JSON.stringify({ defaultPageMode: "up_down" }));
    });
    const prompt = page.getByRole("dialog", { name: "读完确认" });
    await page.goto(`/reader/${comic.id}?page=1`);
    await expect(page.locator(".up-down-page img").first()).toBeVisible();
    await page.waitForTimeout(2500);
    await expect(prompt).toHaveCount(0);
    await page.mouse.move(195, 400);
    await expect(async () => {
      await page.mouse.wheel(0, 3000);
      await expect(prompt).toBeVisible({ timeout: 2500 });
    }).toPass({ timeout: 15000 });
    await shot(page, "prompt-phone");
    await prompt.getByRole("button", { name: "读完了" }).click();
    await expect.poll(state).toBe("read:6");

    // 手机详情页：点标签改回未读
    await page.goto(`/comic/${comic.id}`);
    const chip = page.locator(".reading-status-chip");
    await expect(chip).toContainText("已读");
    await chip.click();
    await page.waitForTimeout(400);
    await shot(page, "sheet-phone");
    await page.locator(".van-action-sheet__item", { hasText: "未读" }).click();
    await expect(chip).toContainText("未读");
    await expect.poll(state).toBe("unread:1");
  });
});

test("preview comics ask only when every page is cached", async ({ page, request }) => {
  test.setTimeout(60000);
  const id = `DONEREC${Date.now()}`;
  await api(request, "POST", "/recommendation/add", { id, title: "预览读完E2E", total_page: 3 });
  try {
    const detail = () => api(request, "GET", `/recommendation/detail?recommendation_id=${id}`);
    const state = async () => {
      const data = await detail();
      return `${data.reading_status}:${data.current_page}`;
    };
    let cached = [1, 2];
    const ok = (data) => ({ json: { code: 200, msg: "ok", data } });
    await page.route("**/recommendation/cache/status**", (route) => route.fulfill(ok({ is_cached: true, cached_pages: cached })));
    await page.route("**/recommendation/cache/page_dims**", (route) => route.fulfill(ok({ dims: [[600, 900], [600, 900], [600, 900]] })));
    await page.route("**/recommendation/cache/image**", (route) => route.fulfill({ contentType: "image/png", body: grayPng(600, 900, 90) }));
    await page.addInitScript(() => {
      window.localStorage.setItem("comic_config", JSON.stringify({ defaultPageMode: "left_right", singlePageBrowsing: true }));
    });
    const prompt = page.getByRole("dialog", { name: "读完确认" });
    const open = async (n) => {
      await page.goto(`/recommendation-reader/${id}?page=${n}`);
      await expect(page.locator(`img.comic-image[data-page="${n}"]`)).toBeVisible();
    };
    await open(2);
    await page.waitForTimeout(3000);
    await expect(prompt).toHaveCount(0);
    cached = [1, 2, 3];
    await open(2);
    await page.waitForTimeout(1200);
    await page.keyboard.press("ArrowRight");
    await prompt.getByRole("button", { name: "读完了" }).click();
    await expect.poll(state).toBe("read:3");

    await page.goto(`/recommendation/${id}`);
    const chip = page.locator(".reading-status-chip");
    await expect(chip).toContainText("已读");
    await page.getByTitle("编辑信息").click();
    const dialog = page.getByRole("dialog", { name: "编辑漫画信息" });
    await page.waitForTimeout(400);
    await shot(page, "edit-preview");
    await dialog.getByLabel("作者", { exact: true }).fill("预览作者");
    await dialog.getByRole("radio", { name: "在读" }).click();
    await dialog.getByRole("button", { name: "保存" }).click();
    await expect(chip).toContainText("在读");
    await expect.poll(state).toBe("reading:3");
    expect((await detail()).author).toBe("预览作者");
  } finally {
    await request.delete(`${BACKEND_BASE_URL}/api/v1/recommendation/delete?recommendation_id=${id}`);
  }
});
