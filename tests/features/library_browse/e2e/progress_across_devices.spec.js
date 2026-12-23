const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护多端进度同步（两个互相独立的浏览器环境当两台设备）和安卓外壳弹键盘时的布局。
 * - 测试步骤:
 *   1. 设备一放视频到 40 秒暂停；设备二打开同一个视频；设备二再拖到 70 秒，设备一回到窗口。
 *   2. 设备二先打开过漫画详情（有缓存），设备一读到第 5 页；设备二回到窗口，再打开阅读器。
 *   3. 三段视频合成一个，设备一放第 2 集；设备二打开后点播放；设备二换到第 3 集，设备一（早就打开的详情页）回到窗口再点播放。
 *   4. 模拟安卓外壳，打开带输入框的对话框，通知键盘高度。
 * - 预期结果:
 *   1. 设备二从 40 秒开始；设备一跟到 70 秒。
 *   2. 设备二详情页显示第 5 页，阅读器停在第 5 页。
 *   3. 设备二从第 2 集开始放，设备一从第 3 集开始放。
 *   4. 侧边栏高度不变，对话框整个在键盘上面；收起键盘后恢复。
 * - 历史变更:
 *   - 2026-12-24: 新增。
 *   - 2026-12-24: 加上记住看到第几集。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const ROOT = path.join(__dirname, "../../../../tests/.runtime/e2e/sources/progress-sync-e2e");
const PNG = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII=",
  "base64",
);
const hasFfmpeg = spawnSync("ffmpeg", ["-version"]).status === 0;

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

async function importFolder(request, type, dir) {
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: type, path: dir });
  await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`);
  return async () => {
    await request.delete(`${BACKEND_BASE_URL}/api/v1/local-library/watch/folders/${folder.id}`);
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 20, retryDelay: 200 });
    const missing = (await api(request, "GET", `/local-library/missing?content_type=${type}&refresh=1`)).items;
    const ids = missing.filter((item) => item.location.includes("progress-sync-e2e")).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: type, ids });
  };
}

async function findId(request, type, title) {
  const list = (await api(request, "GET", `/${type}/list?paginate=1&summary=1&page=1&page_size=200`)).items;
  return list.find((item) => item.title.includes(title)).id;
}

const refocus = (page) => page.evaluate(() => window.dispatchEvent(new Event("focus")));

test("video position follows between devices", async ({ browser, page, request, baseURL }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(90000);
  const dir = path.join(ROOT, "video");
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "color=c=gray:s=160x90:r=5:d=120", "-c:v", "libvpx", "-g", "5", path.join(dir, "进度同步视频E2E.webm")]);
  const cleanup = await importFolder(request, "video", dir);
  const other = await browser.newContext({ baseURL, viewport: { width: 1280, height: 800 } });
  try {
    const id = await findId(request, "video", "进度同步视频E2E");
    const key = `video:${id}:1`;
    const saved = async () => (await api(request, "GET", `/video/positions?keys=${encodeURIComponent(key)}`)).items[key]?.seconds;
    const play = async (target) => {
      await target.goto(`/video/${id}?autoplay=1`);
      await target.waitForFunction(() => document.querySelector("video")?.readyState >= 1, null, { timeout: 20000 });
    };
    const seek = (target, seconds) => target.evaluate(async (time) => {
      const el = document.querySelector("video");
      el.muted = true;
      el.currentTime = time;
      await el.play();
      await new Promise((resolve) => setTimeout(resolve, 600));
      el.pause();
    }, seconds);
    const at = (target) => target.evaluate(() => document.querySelector("video").currentTime);

    await play(page);
    await seek(page, 40);
    await expect.poll(saved).toBeGreaterThanOrEqual(40);

    const second = await other.newPage();
    await play(second);
    await expect.poll(() => at(second)).toBeGreaterThanOrEqual(40);
    expect(await at(second)).toBeLessThan(50);

    await seek(second, 70);
    await expect.poll(saved).toBeGreaterThanOrEqual(70);
    await refocus(page);
    await expect.poll(() => at(page)).toBeGreaterThanOrEqual(70);
    // 停着不动的那台关掉，不会把进度改回去
    await seek(second, 90);
    await expect.poll(saved).toBeGreaterThanOrEqual(90);
    await page.goto("/home");
    await page.waitForTimeout(800);
    expect(await saved()).toBeGreaterThanOrEqual(90);
  } finally {
    await other.close();
    // 视频还开着时文件删不掉
    await page.goto("about:blank");
    await cleanup();
  }
});

test("last watched episode follows between devices", async ({ browser, page, request, baseURL }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(90000);
  const dir = path.join(ROOT, "parts");
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  const names = ["甲", "乙", "丙"].map((name) => `分集同步E2E${name}`);
  for (const [i, name] of names.entries()) {
    execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", `color=c=gray:s=${160 + i * 16}x90:r=5:d=60`, "-c:v", "libvpx", path.join(dir, `${name}.webm`)]);
  }
  const cleanup = await importFolder(request, "video", dir);
  const other = await browser.newContext({ baseURL, viewport: { width: 1280, height: 800 } });
  try {
    const ids = [];
    for (const name of names) ids.push(await findId(request, "video", name));
    const id = ids[0];
    await api(request, "POST", "/video/local-episodes/merge", { target_id: id, source_ids: ids.slice(1) });
    const saved = async () => (await api(request, "GET", `/video/detail?video_id=${id}`)).current_unit;
    const active = (target) => target.locator(".episode-card.is-active .episode-index");
    const card = (target, n) => target.locator(".episode-card").nth(n - 1);
    const playing = (target) => target.waitForFunction(() => document.querySelector("video")?.readyState >= 1, null, { timeout: 20000 });

    // 设备一：没看过时没有选中的，点第 2 集
    await page.goto(`/video/${id}`);
    await expect(page.locator(".episode-card")).toHaveCount(3);
    await expect(active(page)).toHaveCount(0);
    await expect(page.locator(".play-text")).toHaveText("点击播放");
    await card(page, 2).click();
    await playing(page);
    await expect.poll(saved).toBe(2);
    await page.goto(`/video/${id}`);
    await expect(active(page)).toHaveText("P2");

    // 设备二：接着第 2 集，再换到第 3 集
    const second = await other.newPage();
    await second.goto(`/video/${id}`);
    await expect(second.locator(".play-text")).toHaveText("继续播放 P2");
    if (process.env.E2E_SHOT_DIR) await second.screenshot({ path: path.join(process.env.E2E_SHOT_DIR, "episode.png") });
    await second.locator(".video-preview").click();
    await playing(second);
    await expect(active(second)).toHaveText("P2");
    await card(second, 3).click();
    await expect.poll(saved).toBe(3);

    // 设备一的详情页一直开着：没回到窗口就直接点播放，也从第 3 集开始
    await expect(active(page)).toHaveText("P2");
    await page.locator(".video-preview").click();
    await playing(page);
    await expect(active(page)).toHaveText("P3");
    await page.goto(`/video/${id}`);
    await expect(active(page)).toHaveText("P3");
    await api(request, "PUT", "/video/progress", { video_id: id, unit: 2 });
    await refocus(page);
    await expect(active(page)).toHaveText("P2");

    const item = (await api(request, "GET", "/history/list?content_type=video")).items.find((row) => row.id === id);
    expect(item.current_unit).toBe(2);
  } finally {
    await other.close();
    // 视频还开着时文件删不掉
    await page.goto("about:blank");
    await cleanup();
  }
});

test("comic progress follows between devices", async ({ page, request }) => {
  test.setTimeout(60000);
  const dir = path.join(ROOT, "comic");
  const folder = path.join(dir, "[作者P]", "进度同步漫画E2E");
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(folder, { recursive: true });
  for (let i = 1; i <= 8; i += 1) fs.writeFileSync(path.join(folder, `${i}.png`), PNG);
  const cleanup = await importFolder(request, "comic", dir);
  try {
    const id = await findId(request, "comic", "进度同步漫画E2E");
    await page.goto(`/comic/${id}`);
    await expect(page.getByRole("button", { name: /开始阅读/ }).first()).toBeVisible();
    await page.waitForTimeout(500);
    // 另一台设备读到第 5 页
    await api(request, "PUT", "/comic/progress", { comic_id: id, current_page: 5 });
    await refocus(page);
    const go = page.getByRole("button", { name: /第 5 页/ }).first();
    await expect(go).toBeVisible();
    await api(request, "PUT", "/comic/progress", { comic_id: id, current_page: 6 });
    await go.click();
    await expect(page.getByText(/^6\s*\/\s*8/).first()).toBeAttached({ timeout: 10000 });
  } finally {
    await cleanup();
  }
});

test("android keyboard leaves the sidebar alone and dialogs move above it", async ({ page }) => {
  await page.addInitScript(() => {
    window.UltimateAndroid = { setTheme() {}, keyboardOverlay(on) { window.__overlayOn = on; }, features: () => "" };
  });
  await page.goto("/library");
  const pane = page.locator(".f-pane").last();
  await expect(pane).toBeVisible();
  expect(await page.evaluate(() => window.__overlayOn)).toBe(true);
  const before = await pane.boundingBox();
  await page.getByRole("button", { name: /^筛选/ }).first().click();
  const dialog = page.getByRole("dialog", { name: "筛选" });
  const input = dialog.locator("input[type=search]").first();
  await input.click();
  await page.evaluate(() => window.__ulwKeyboard(380));
  await page.waitForTimeout(400);
  if (process.env.E2E_SHOT_DIR) await page.screenshot({ path: path.join(process.env.E2E_SHOT_DIR, "keyboard.png") });
  expect(await pane.boundingBox()).toEqual(before);
  const box = await dialog.boundingBox();
  expect(box.y).toBeGreaterThanOrEqual(0);
  expect(box.y + box.height).toBeLessThanOrEqual(420);
  const field = await input.boundingBox();
  expect(field.y).toBeGreaterThanOrEqual(box.y);
  const footer = await dialog.locator(".f-dialog__footer").boundingBox();
  expect(field.y + field.height).toBeLessThanOrEqual(footer.y);
  await page.evaluate(() => window.__ulwKeyboard(0));
  await expect.poll(async () => (await dialog.boundingBox()).height).toBeGreaterThan(420);
});