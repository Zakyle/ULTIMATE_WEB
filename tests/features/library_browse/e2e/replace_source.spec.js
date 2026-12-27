const { execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const { test, expect, removeDir } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护详情页「更多 → 替换文件」：记录不变，只换成新的资源；换下来的旧文件不会被文件夹同步再导入。
 * - 测试步骤:
 *   1. 桌面端：同步一本文件夹漫画，读到第 2 页、打分；把更好的 zip 放进同一个监视文件夹并同步（成了另一条），再在详情页替换。
 *   2. 手机端：同步一个视频，把名字完全不同的新文件放进去，在详情页粘贴路径替换。
 * - 预期结果:
 *   1. 提示已经有重复的一条，确认后只剩原来那条：评分、进度还在，页数、封面、图片地址都换新；再同步一次不多出条目，旧文件还在磁盘上。
 *   2. 同一条视频指向新文件，再同步一次不多出条目。
 * - 历史变更:
 *   - 2026-12-28: 新增。
 */
const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const SOURCES = path.join(__dirname, "../../../../tests/.runtime/e2e/sources");
const PNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII=", "base64");

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

const shot = async (page, name) => {
  if (process.env.E2E_SHOT_DIR) await page.screenshot({ path: path.join(process.env.E2E_SHOT_DIR, `${name}.png`) });
};

async function watched(request, contentType, name) {
  const root = path.join(SOURCES, name);
  await removeDir(root);
  fs.mkdirSync(root, { recursive: true });
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: contentType, path: root });
  const titles = async () => {
    const data = await api(request, "GET", contentType === "comic" ? "/comic/list" : "/video/list?paginate=1&summary=1&page=1&page_size=200");
    return (Array.isArray(data) ? data : data.items || data.comics).filter((item) => item.title.includes("替换测试"));
  };
  return {
    root,
    titles,
    sync: () => api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`),
    cleanup: async () => {
      await request.delete(`${BACKEND_BASE_URL}/api/v1/local-library/watch/folders/${folder.id}`);
      await removeDir(root);
      const missing = (await api(request, "GET", `/local-library/missing?content_type=${contentType}&refresh=1`)).items;
      const ids = missing.filter((item) => item.title.includes("替换测试") || item.location.includes(name)).map((item) => item.id);
      if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: contentType, ids });
    },
  };
}

test("comic folder is replaced by an archive and keeps its record", async ({ browser, request, baseURL }) => {
  const library = await watched(request, "comic", "replace-comic-e2e");
  const context = await browser.newContext({ baseURL, viewport: { width: 1440, height: 900 } });
  try {
    const old = path.join(library.root, "[作者R]", "替换测试旧版");
    fs.mkdirSync(old, { recursive: true });
    for (const page of ["001.png", "002.png", "003.png"]) fs.writeFileSync(path.join(old, page), PNG);
    await library.sync();
    const [comic] = await library.titles();
    await api(request, "PUT", "/comic/score", { comic_id: comic.id, score: 4 });
    await api(request, "PUT", "/comic/progress", { comic_id: comic.id, current_page: 2 });
    const before = await api(request, "GET", `/comic/detail?comic_id=${comic.id}`);
    const oldImages = await api(request, "GET", `/comic/images?comic_id=${comic.id}`);

    // 更好的版本先被同步进来，成了单独的一条
    const extra = path.join(SOURCES, "replace-pages");
    fs.mkdirSync(extra, { recursive: true });
    const pages = ["001.png", "002.png", "003.png", "004.png", "005.png"].map((name) => path.join(extra, name));
    for (const page of pages) fs.writeFileSync(page, PNG);
    const archive = path.join(library.root, "[作者R]", "替换测试高清.zip");
    execFileSync("python", ["-m", "zipfile", "-c", archive, ...pages]);
    await library.sync();
    expect(await library.titles()).toHaveLength(2);

    const page = await context.newPage();
    await page.goto(`/comic/${comic.id}`);
    await page.locator("[title^='更多'], [aria-label^='更多']").first().click();
    await page.getByText("替换文件", { exact: true }).click();
    const dialog = page.locator(".replace-source");
    await expect(dialog.getByText(old)).toBeVisible();
    // 地址栏用统一的文本框样式，聚焦时不套粗框
    const address = dialog.getByLabel("电脑上的路径");
    await address.click();
    expect(await address.evaluate((el) => [getComputedStyle(el).outlineStyle, getComputedStyle(el).boxShadow])).toEqual(["none", "none"]);
    await expect(dialog.locator(".f-textbox")).toHaveCount(1);
    await shot(page, "replace-focus-desktop");
    await dialog.getByRole("button", { name: /替换测试高清\.zip/ }).click();
    await shot(page, "replace-comic-desktop");
    await page.getByRole("button", { name: "替换", exact: true }).click();
    await expect(page.getByText("这个文件已经在库里了")).toBeVisible();
    await shot(page, "replace-comic-duplicate");
    await page.getByRole("button", { name: "继续替换" }).click();
    await expect(dialog).toHaveCount(0);
    // 详情页的封面、内容预览只下小图，而且带着新文件的版本
    await expect(page.locator(".preview-image")).toHaveCount(5);
    await expect(page.locator(".preview-image").first()).toHaveAttribute("src", /&v=[^&]+&thumb=2$/);
    await expect(page.locator(".hero-cover img").first()).toHaveAttribute("src", /cover-thumbnail\?.*w=640/);

    const after = await api(request, "GET", `/comic/detail?comic_id=${comic.id}`);
    expect(after.total_page).toBe(5);
    for (const key of ["id", "title", "author", "score", "current_page", "reading_status"]) expect(after[key]).toEqual(before[key]);
    expect(after.cover_url).not.toBe(before.cover_url);
    const images = await api(request, "GET", `/comic/images?comic_id=${comic.id}`);
    expect(images).toHaveLength(5);
    expect(images[0]).not.toBe(oldImages[0]);
    expect((await request.get(`${BACKEND_BASE_URL}${images[4]}`)).status()).toBe(200);
    expect((await library.titles()).map((item) => item.id)).toEqual([comic.id]);

    await library.sync();
    expect((await library.titles()).map((item) => item.id)).toEqual([comic.id]);
    expect(fs.existsSync(path.join(old, "001.png"))).toBe(true);
  } finally {
    await context.close();
    await library.cleanup();
  }
});

test("video file is replaced from a phone by pasting the path", async ({ browser, request, baseURL }) => {
  const library = await watched(request, "video", "replace-video-e2e");
  const context = await browser.newContext({ baseURL, viewport: { width: 390, height: 800 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  try {
    fs.writeFileSync(path.join(library.root, "替换测试视频.mp4"), Buffer.alloc(2048));
    await library.sync();
    const [video] = await library.titles();
    await api(request, "PUT", "/video/score", { video_id: video.id, score: 5 });
    const other = path.join(SOURCES, "replace-video-new");
    fs.mkdirSync(other, { recursive: true });
    const fresh = path.join(other, "remux 2160p.mkv");
    fs.writeFileSync(fresh, Buffer.alloc(4096));

    const page = await context.newPage();
    await page.goto(`/video/${video.id}`);
    await page.getByTitle("更多操作").click();
    await page.getByText("替换文件", { exact: true }).click();
    const sheet = page.locator(".replace-source");
    await expect(sheet.getByRole("button", { name: /替换测试视频\.mp4/ })).toBeVisible();
    await sheet.getByLabel("电脑上的路径").fill(`"${fresh}"`);
    await shot(page, "replace-focus-phone");
    await sheet.getByRole("button", { name: "打开" }).click();
    await expect(sheet.getByRole("button", { name: /remux 2160p\.mkv/ })).toHaveClass(/is-on/);
    await shot(page, "replace-video-phone");
    await sheet.getByRole("button", { name: "替换", exact: true }).click();
    await expect(sheet).toBeHidden();

    const source = await api(request, "GET", `/local-library/source?content_type=video&id=${video.id}`);
    expect(source.parts.map((part) => part.path)).toEqual([fresh]);
    const detail = await api(request, "GET", `/video/detail?video_id=${video.id}`);
    expect([detail.title, detail.score]).toEqual([video.title, 5]);
    await library.sync();
    expect((await library.titles()).map((item) => item.id)).toEqual([video.id]);
  } finally {
    await context.close();
    await library.cleanup();
    await removeDir(path.join(SOURCES, "replace-video-new"));
    const missing = (await api(request, "GET", "/local-library/missing?content_type=video&refresh=1")).items;
    const ids = missing.filter((item) => item.location.includes("replace-video-new")).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "video", ids });
  }
});