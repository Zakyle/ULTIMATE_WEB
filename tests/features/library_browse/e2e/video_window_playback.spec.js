const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const { test, expect, removeDir } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护详情页窗口播放：安卓外壳的原生播放器该放在哪里，手机浏览器转屏进出全屏。
 * - 测试步骤:
 *   1. 模拟带 inline 能力的安卓外壳（平板、手机两种尺寸），在详情页点播放、滚动页面、打开对话框、换集、关掉播放器。
 *   2. 模拟旧版外壳（没有 inline）点播放。
 *   3. 模拟手机浏览器，放着视频把屏幕横过来、再转回来。
 *   4. 放一个小时长的视频，在进度条上停住，那张预览图第一次取失败，再停一次。
 * - 预期结果:
 *   1. 位置和页面上留的那块一致，滚动后钉在顶栏下面、不再变；对话框盖住画面时通知让开，关掉后恢复；没碰到画面的底部面板不让开；播放器关掉后页面还原。
 *   2. 不带位置，页面不留窗口。
 *   3. 横过来进全屏，转回来退出。
 *   4. 铺底 120 张；第二次停住时重新去取。
 * - 历史变更:
 *   - 2026-12-26: 新增。
 */
const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const ROOT = path.join(__dirname, "../../../../tests/.runtime/e2e/sources/window-playback-e2e");
const hasFfmpeg = spawnSync("ffmpeg", ["-version"]).status === 0;

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

async function prepare(request, seconds = 60) {
  await removeDir(ROOT);
  fs.mkdirSync(ROOT, { recursive: true });
  const first = path.join(ROOT, "窗口播放甲E2E.webm");
  execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", `color=c=gray:s=160x90:r=${seconds > 600 ? 1 : 5}:d=${seconds}`, "-c:v", "libvpx", "-g", "5", first]);
  fs.copyFileSync(first, path.join(ROOT, "窗口播放乙E2E.webm"));
  fs.appendFileSync(path.join(ROOT, "窗口播放乙E2E.webm"), Buffer.alloc(16));
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: "video", path: ROOT });
  await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`);
  const list = (await api(request, "GET", "/video/list?paginate=1&summary=1&page=1&page_size=200")).items;
  const ids = list.filter((item) => item.title.includes("窗口播放")).map((item) => item.id);
  const id = list.find((item) => item.title.includes("窗口播放甲E2E")).id;
  // 普通视频才有同文件夹的播放列表
  await api(request, "PUT", "/video/kind", { video_ids: ids, kind: "general" });
  const cleanup = async () => {
    await request.delete(`${BACKEND_BASE_URL}/api/v1/local-library/watch/folders/${folder.id}`);
    await removeDir(ROOT);
    const missing = (await api(request, "GET", "/local-library/missing?content_type=video&refresh=1")).items;
    const ids = missing.filter((item) => item.location.includes("window-playback-e2e")).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "video", ids });
  };
  return { id, cleanup };
}

function mockShell(features) {
  window.__posts = [];
  window.UltimateAndroid = {
    setTheme() {},
    keyboardOverlay() {},
    features: () => features,
    post: (json) => window.__posts.push(JSON.parse(json)),
  };
}

const posts = (page, type) => page.evaluate((t) => window.__posts.filter((p) => p.type === t), type);
const shot = async (page, name) => {
  if (process.env.E2E_SHOT_DIR) await page.screenshot({ path: path.join(process.env.E2E_SHOT_DIR, `${name}.png`) });
};
const rect = ({ x, y, w, h }) => ({ x, y, w, h });

for (const [name, viewport, scale] of [["tablet", { width: 1280, height: 800 }, 1.5], ["phone", { width: 390, height: 800 }, 3]]) {
  test(`android shell gets the window position on ${name}`, async ({ browser, request, baseURL }) => {
    test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
    test.setTimeout(90000);
    const { id, cleanup } = await prepare(request);
    const context = await browser.newContext({ baseURL, viewport, deviceScaleFactor: scale, hasTouch: true, isMobile: true });
    try {
      const page = await context.newPage();
      await page.addInitScript(mockShell, "player,inline,reader");
      await page.goto(`/video/${id}?autoplay=1`);
      await expect.poll(async () => (await posts(page, "player.open")).length).toBeGreaterThan(0);
      const open = (await posts(page, "player.open")).at(-1);
      expect(open.videoId).toBe(id);
      expect(open.inline.w).toBeGreaterThan(0);
      const stage = page.locator(".video-stage");
      await expect(stage).toHaveClass(/is-native-inline/);

      const player = page.locator(".vp");
      const current = async () => {
        const list = await posts(page, "player.layout");
        return list.length ? list.at(-1) : open.inline;
      };
      const expected = async () => {
        const box = await player.boundingBox();
        return { x: Math.round(box.x * scale), y: Math.round(box.y * scale), w: Math.round(box.width * scale), h: Math.round(box.height * scale) };
      };
      const matches = async () => {
        const [a, b] = [rect(await current()), await expected()];
        return Object.keys(b).every((k) => Math.abs(a[k] - b[k]) <= 1);
      };
      await expect.poll(matches).toBe(true);
      expect((await current()).hidden).toBe(false);
      await shot(page, `inline-${name}-top`);

      // 滚下去：钉在顶栏下面，不跟着走；下面的内容从它下面过
      await page.evaluate(() => window.scrollTo(0, 260));
      await page.waitForTimeout(500);
      await expect.poll(matches).toBe(true);
      const pinned = rect(await current());
      const scrolled = await page.evaluate(() => window.scrollY);
      expect(scrolled).toBeGreaterThan(80);
      await page.evaluate(() => window.scrollTo(0, 400));
      await page.waitForTimeout(500);
      const count = (await posts(page, "player.layout")).length;
      expect(rect(await current())).toEqual(pinned);
      expect(pinned.y).toBeGreaterThanOrEqual(0);
      expect(pinned.y).toBeLessThan(110 * scale);
      await shot(page, `inline-${name}-scrolled`);
      await page.waitForTimeout(700);
      expect((await posts(page, "player.layout")).length).toBe(count);

      // 弹出对话框：让开；关掉：回来
      await page.evaluate(() => window.scrollTo(0, 0));
      await page.locator(".info-edit-btn").first().evaluate((el) => el.dispatchEvent(new MouseEvent("click", { bubbles: true })));
      const dialog = page.getByRole("dialog").first();
      await expect(dialog).toBeVisible();
      await shot(page, `inline-${name}-dialog`);
      if (name === "tablet") {
        await expect.poll(async () => (await current()).hidden).toBe(true);
        await dialog.getByRole("button", { name: "取消" }).click();
      } else {
        // 手机上是底部面板，没碰到画面：接着放，不用让开
        await page.waitForTimeout(700);
        expect((await current()).hidden).toBe(false);
        await page.mouse.click(195, 30);
      }
      await expect(dialog).toBeHidden();
      await expect.poll(async () => (await current()).hidden).toBe(false);

      // 放上一个：还在窗口里，视频编号跟着变
      await page.evaluate(() => window.__ulwApp.emit("player.prev", {}));
      await expect.poll(async () => (await posts(page, "player.open")).at(-1).videoId).not.toBe(id);
      expect((await posts(page, "player.open")).at(-1).inline.w).toBeGreaterThan(0);
      await expect(stage).toHaveClass(/is-native-inline/);

      await page.evaluate(() => window.__ulwApp.emit("player.close", { time: 3 }));
      await expect(stage).not.toHaveClass(/is-native-inline/);
      await expect(page.locator(".vp")).not.toHaveClass(/vp--native/);

      // 离开页面：通知外壳关掉
      await page.goto("about:blank");
    } finally {
      await context.close();
      await cleanup();
    }
  });
}

test("older android shell keeps opening full screen", async ({ page, request }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(90000);
  const { id, cleanup } = await prepare(request);
  try {
    await page.addInitScript(mockShell, "player,reader");
    await page.goto(`/video/${id}?autoplay=1`);
    await expect.poll(async () => (await posts(page, "player.open")).length).toBeGreaterThan(0);
    expect((await posts(page, "player.open")).at(-1).inline).toBeUndefined();
    await expect(page.locator(".video-stage")).not.toHaveClass(/is-native-inline/);
    await page.waitForTimeout(500);
    expect(await posts(page, "player.layout")).toEqual([]);
  } finally {
    await page.goto("about:blank");
    await cleanup();
  }
});

test("phone browser enters and leaves full screen when turned", async ({ browser, request, baseURL }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(90000);
  const { id, cleanup } = await prepare(request);
  const context = await browser.newContext({ baseURL, viewport: { width: 390, height: 800 }, hasTouch: true, isMobile: true });
  try {
    const page = await context.newPage();
    await page.addInitScript(() => {
      const fake = Object.assign(new EventTarget(), { type: "portrait-primary", locks: 0, lock() { this.locks += 1; return Promise.resolve(); }, unlock() {} });
      Object.defineProperty(screen, "orientation", { configurable: true, get: () => fake });
      window.__turn = (type) => { fake.type = type; fake.dispatchEvent(new Event("change")); };
    });
    await page.goto(`/video/${id}?autoplay=1`);
    await page.waitForFunction(() => document.querySelector("video")?.readyState >= 1, null, { timeout: 20000 });
    const full = () => page.evaluate(() => Boolean(document.fullscreenElement));
    // 没在放：转屏不进全屏
    await page.evaluate(() => { const el = document.querySelector("video"); el.muted = true; el.pause(); });
    await page.waitForTimeout(200);
    await page.locator(".vp").tap({ position: { x: 30, y: 70 } });
    await page.evaluate(() => window.__turn("landscape-primary"));
    await page.waitForTimeout(300);
    expect(await full()).toBe(false);
    await page.evaluate(() => window.__turn("portrait-primary"));

    await page.evaluate(() => document.querySelector("video").play());
    await page.waitForTimeout(300);
    await page.locator(".vp").tap({ position: { x: 30, y: 70 } });
    await page.evaluate(() => window.__turn("landscape-primary"));
    await expect.poll(full).toBe(true);
    // 转屏进来的不锁方向，不然转回来收不到
    expect(await page.evaluate(() => screen.orientation.locks)).toBe(0);
    await page.evaluate(() => window.__turn("portrait-primary"));
    await expect.poll(full).toBe(false);
    expect(await page.evaluate(() => document.querySelector("video").paused)).toBe(false);
    await page.goto("about:blank");
  } finally {
    await context.close();
    await cleanup();
  }
});

test("long video gets dense previews and retries a failed one", async ({ page, request }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(90000);
  const { id, cleanup } = await prepare(request, 3600);
  try {
    const points = new Set();
    page.on("request", (req) => {
      const url = new URL(req.url());
      if (url.pathname.includes("/video/local-frames/")) url.searchParams.get("at").split(",").forEach((ms) => points.add(ms));
    });
    // 停住时要的精确那张：第一次断网，之后恢复
    const wanted = [];
    let broken = true;
    await page.route("**/video/local-frame/**", (route) => {
      const url = route.request().url();
      if (points.has(url.match(/(\d+)\.jpg/)[1])) return route.continue();
      wanted.push(url);
      return broken ? route.abort() : route.continue();
    });
    await page.goto(`/video/${id}?autoplay=1`);
    await page.waitForFunction(() => document.querySelector("video")?.readyState >= 1, null, { timeout: 20000 });
    // 一小时：30 秒一张，共 120 张
    await expect.poll(() => points.size, { timeout: 40000 }).toBe(120);

    const bar = await page.locator(".vp-progress").first().boundingBox();
    const y = bar.y + bar.height / 2;
    const hover = async () => {
      await page.mouse.move(bar.x + bar.width * 0.3, y);
      await page.mouse.move(bar.x + bar.width * 0.4031, y, { steps: 3 });
    };
    await hover();
    await expect.poll(() => wanted.length).toBeGreaterThan(0);
    await page.waitForTimeout(500);
    const target = wanted.at(-1);
    broken = false;
    await hover();
    await expect.poll(() => wanted.filter((url) => url === target).length).toBeGreaterThan(1);
  } finally {
    await page.goto("about:blank");
    await cleanup();
  }
});
