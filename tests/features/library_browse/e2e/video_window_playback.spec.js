const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const { test, expect, removeDir } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护详情页窗口播放：安卓外壳的原生播放器该放在哪里，手机浏览器转屏进出全屏。
 * - 测试步骤:
 *   1. 模拟带 window 能力的安卓外壳（平板、手机两种尺寸），在详情页点播放、滚动页面、打开对话框、换集、关掉播放器。
 *   2. 模拟旧版外壳（没有 window，或只有不会缩小的 inline）点播放。
 *   3. 模拟手机浏览器，放着视频把屏幕横过来、再转回来。
 *   5. 模拟 iOS App 打开放视频用的那一页，关掉原生播放器再点播放；再把网页重新打开（系统收走网页进程后 App 会这么做）。
 *   4. 放一个小时长的视频，在进度条上停住，那张预览图第一次取失败，再停一次。
 * - 预期结果:
 *   1. 点播放前后封面和窗口一样大、位置不变；往下滚时窗口缩小并停在顶栏下面，后面垫着不透明的底板（设了壁纸也一样），不会误判成被盖住，位置不用重报；对话框盖住画面时通知让开，关掉后恢复；没碰到画面的底部面板不让开；播放器关掉后页面还原。
 *   2. 不带位置，页面不留窗口。
 *   3. 横过来进全屏，转回来退出。
 *   4. 铺底 120 张；第二次停住时重新去取。
 *   5. 原生播放器在放时网页的 <video> 不占着视频（不然会把整个文件下载进内存）；关掉后还能再放；重新打开后给的还是同一个地址、同一集。
 * - 历史变更:
 *   - 2026-12-26: 新增。
 *   - 2026-12-28: 新增 iOS App 里网页不下载视频、网页重新打开后能接上。
 *   - 2026-12-26: 窗口改成和封面一样大，往下滚时缩小、停在顶栏下面，后面垫不透明的底板。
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

/** 按外壳的算法（PlayerWindow.follow）算出窗口现在在哪，并画一块假的画面，截图里看得到 */
const drawWindow = (page, data) => page.evaluate((d) => {
  const k = window.devicePixelRatio;
  let top = d.y / k - window.scrollY;
  const [pin, min, w, h] = [d.pin / k, d.min / k, d.w / k, d.h / k];
  let scale = 1;
  if (top < pin) {
    scale = Math.max(min, h - (pin - top)) / h;
    top = pin;
  }
  let el = document.querySelector("#fake-window");
  if (!el) document.body.append(el = Object.assign(document.createElement("div"), { id: "fake-window" }));
  el.style.cssText = `position:fixed;z-index:9999;pointer-events:none;transform-origin:50% 0;left:${d.x / k}px;top:0;width:${w}px;height:${h}px;`
    + `border-radius:${d.radius / k}px;background:linear-gradient(135deg,#246,#a63);transform:translateY(${top}px) scale(${scale})`;
  return { top, scale, height: h * scale };
}, data);

for (const [name, viewport, scale] of [["tablet", { width: 1280, height: 800 }, 1.5], ["phone", { width: 390, height: 800 }, 3]]) {
  test(`android shell gets the window position on ${name}`, async ({ browser, request, baseURL }) => {
    test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
    test.setTimeout(90000);
    const { id, cleanup } = await prepare(request);
    // 手机这条顺便开着系统的「减少动画」：底板跟着滚动走，不能被全局的动画设置弄坏
    const reducedMotion = name === "phone" ? "reduce" : "no-preference";
    const context = await browser.newContext({ baseURL, viewport, deviceScaleFactor: scale, hasTouch: true, isMobile: true, reducedMotion });
    try {
      const page = await context.newPage();
      await page.addInitScript(mockShell, "player,window,reader");
      await page.addInitScript(() => localStorage.setItem("ultimate.player.prefs", JSON.stringify({ bufferAhead: "60", meteredFollow: true })));
      await page.goto(`/video/${id}`);
      const cover = page.locator(".video-preview");
      await expect(cover).toBeVisible();
      await page.waitForTimeout(700);
      const before = await cover.boundingBox();
      await shot(page, `inline-${name}-cover`);
      await cover.click();
      await expect.poll(async () => (await posts(page, "player.open")).length).toBeGreaterThan(0);
      const open = (await posts(page, "player.open")).at(-1);
      expect(open.videoId).toBe(id);
      expect(open.inline.w).toBeGreaterThan(0);
      expect(open).toMatchObject({ bufferAhead: "60", meteredFollow: true });
      const player = page.locator(".vp");
      await expect(player).toHaveClass(/vp--native/);

      // 点播放前后：大小和位置都不变
      await page.waitForTimeout(500);
      const after = await player.boundingBox();
      for (const k of ["x", "y", "width", "height"]) expect(Math.abs(after[k] - before[k]), k).toBeLessThanOrEqual(1);
      await shot(page, `inline-${name}-top`);

      const current = async () => {
        const list = await posts(page, "player.layout");
        return list.length ? list.at(-1) : open.inline;
      };
      const expected = async () => {
        const box = await player.boundingBox();
        const y = await page.evaluate(() => window.scrollY);
        return { x: Math.round(box.x * scale), y: Math.round((box.y + y) * scale), w: Math.round(box.width * scale), h: Math.round(box.height * scale) };
      };
      const matches = async () => {
        const [a, b] = [rect(await current()), await expected()];
        return Object.keys(b).every((k) => Math.abs(a[k] - b[k]) <= 1);
      };
      await expect.poll(matches).toBe(true);
      expect((await current()).hidden).toBe(false);
      expect((await current()).pin).toBeGreaterThan(30 * scale);
      const shrunk = (await current()).min / (await current()).h;
      expect(shrunk).toBeGreaterThan(0.5);
      expect(shrunk).toBeLessThanOrEqual(0.71);
      expect((await current()).radius).toBeGreaterThan(0);

      // 一开始底板看不见，页面和点播放之前一样
      const shade = page.locator(".video-shade");
      const shadeStyle = () => shade.evaluate((el) => {
        const s = getComputedStyle(el);
        return { opacity: Number(s.opacity), color: s.backgroundColor };
      });
      expect((await shadeStyle()).opacity).toBe(0);
      expect((await drawWindow(page, await current())).scale).toBe(1);

      // 滚下去：窗口一路缩小，停在顶栏下面；底板不透明，把两边和上面都挡住
      const count = (await posts(page, "player.layout")).length;
      const { pin, min, h } = await current();
      const range = (h - min) / scale;
      let last = 1;
      for (const [step, top] of [["third", range * 0.6], ["pinned", range + 40], ["away", before.height + 260]]) {
        await page.evaluate((y) => window.scrollTo(0, y), top);
        await page.waitForTimeout(450);
        const now = await drawWindow(page, await current());
        expect(now.scale).toBeLessThanOrEqual(last);
        last = now.scale;
        expect(await matches()).toBe(true);
        await shot(page, `inline-${name}-scrolled-${step}`);
        const style = await shadeStyle();
        expect(style.opacity, step).toBe(1);
        expect(style.color).toMatch(/^rgb\(/);
        const box = await shade.boundingBox();
        expect(box.y).toBeLessThanOrEqual(0);
        // 底板下沿跟着窗口下沿走，正好垫住整个窗口
        expect(Math.abs(box.y + box.height - (now.top + now.height + 10)), step).toBeLessThanOrEqual(2);
        // 窗口左右两边点到的是底板，不是后面的内容
        for (const x of [box.x + 5, viewport.width - (name === "tablet" ? 44 : 5)]) {
          expect(await page.evaluate(([px, py]) => document.elementFromPoint(px, py).className, [x, pin / scale + 20]), `${step} ${x} ${JSON.stringify(box)}`).toBe("video-shade");
        }
      }
      expect(last).toBeCloseTo(min / h, 2);
      if (name === "tablet") {
        // 设了壁纸：内容区的底色变半透明，底板还得是实色
        for (const theme of ["light", "dark", "sepia"]) {
          const color = await page.evaluate((value) => {
            const root = document.documentElement;
            const old = root.getAttribute("data-theme");
            root.classList.add("has-backdrop");
            root.setAttribute("data-theme", value);
            const found = getComputedStyle(document.querySelector(".video-shade")).backgroundColor;
            root.classList.remove("has-backdrop");
            if (old === null) root.removeAttribute("data-theme"); else root.setAttribute("data-theme", old);
            return found;
          }, theme);
          expect(color, theme).toMatch(/^rgb\(/);
        }
      }
      expect((await posts(page, "player.layout")).length).toBe(count);
      expect((await current()).hidden).toBe(false);
      await page.evaluate(() => document.querySelector("#fake-window").remove());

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
      await expect(player).toHaveClass(/vp--native/);

      await page.evaluate(() => window.__ulwApp.emit("player.close", { time: 3 }));
      await expect(page.locator(".vp")).not.toHaveClass(/vp--native/);
      await expect(shade).toHaveCount(0);
      await expect(page.locator(".video-stage")).not.toHaveClass(/is-native-inline/);

      // 原生播放器在放时网页不下视频；关掉后放回去也不自己下，再点播放从刚才的位置接着放
      const media = () => page.evaluate(() => {
        const el = document.querySelector(".vp-video");
        return { src: el.getAttribute("src"), ready: el.readyState, poster: Boolean(el.poster) };
      });
      const last2 = (await posts(page, "player.open")).at(-1);
      await expect.poll(media).toEqual({ src: last2.url, ready: 0, poster: true });
      await page.waitForTimeout(500);
      expect((await media()).ready).toBe(0);
      await shot(page, `inline-${name}-closed`);
      const opened = (await posts(page, "player.open")).length;
      await page.evaluate(() => document.querySelector(".vp-video").play().catch(() => {}));
      await expect.poll(async () => (await posts(page, "player.open")).length).toBe(opened + 1);
      expect((await posts(page, "player.open")).at(-1)).toMatchObject({ url: last2.url, start: 3 });
      await expect.poll(media).toEqual({ src: null, ready: 0, poster: false });

      // 离开页面：通知外壳关掉
      await page.goto("about:blank");
    } finally {
      await context.close();
      await cleanup();
    }
  });
}

test("android shells without the shrinking window open full screen", async ({ page, request }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(90000);
  const { id, cleanup } = await prepare(request);
  try {
    await page.addInitScript(mockShell, "player,inline,reader");
    await page.goto(`/video/${id}?autoplay=1`);
    await expect.poll(async () => (await posts(page, "player.open")).length).toBeGreaterThan(0);
    expect((await posts(page, "player.open")).at(-1).inline).toBeUndefined();
    await expect(page.locator(".vp")).not.toHaveClass(/vp--native/);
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

test("ios app: the page lets go of the video while the native player has it", async ({ page, request }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(60000);
  const { id, cleanup } = await prepare(request);
  try {
    await page.addInitScript(() => {
      window.__posts = [];
      window.__ulwFeatures = ["modeSwitch", "native", "nativeComic", "nativeMine", "nativeTabs", "nativeHome"];
      window.webkit = { messageHandlers: {
        ultimate: { postMessage: (body) => window.__posts.push(body) },
        ultimateCall: { postMessage: () => Promise.resolve() },
      } };
    });
    const opens = async (count) => {
      await expect.poll(async () => (await posts(page, "player.open")).length).toBe(count);
      return (await posts(page, "player.open")).at(-1);
    };
    const media = () => page.evaluate(() => {
      const el = document.querySelector(".vp-video");
      return { src: el.getAttribute("src"), network: el.networkState, ready: el.readyState };
    });
    const emit = (type, data) => page.evaluate(([t, d]) => window.__ulwApp.emit(t, d), [type, data]);

    await page.goto(`/video/${id}?native=1&autoplay=1`);
    const first = await opens(1);
    expect(first.url).toContain("/local-stream/");
    expect(first.videoId).toBe(id);
    // 源拿下来了，什么都不下载
    await expect.poll(media).toEqual({ src: null, network: 0, ready: 0 });
    await emit("player.time", { time: 12, duration: 60, playing: true, watched: 1, loop: false });
    await page.waitForTimeout(500);
    expect(await media()).toEqual({ src: null, network: 0, ready: 0 });

    // 关掉后放回去，但不自己加载；原生详情页再点播放，从刚才的位置接着放
    await emit("player.close", { time: 20 });
    await expect.poll(async () => (await media()).src).toBe(first.url);
    expect((await media()).ready).toBe(0);
    await emit("native.play", { id });
    const again = await opens(2);
    expect(again.url).toBe(first.url);
    expect(again.start).toBe(20);
    await expect.poll(media).toEqual({ src: null, network: 0, ready: 0 });

    // 网页重新打开：给的是同一个地址，App 认得出来，接着放
    await emit("player.time", { time: 25, duration: 60, playing: false, watched: 1, loop: false });
    await page.reload();
    const reopened = await opens(1);
    expect(reopened.url).toBe(first.url);
    expect(reopened.videoId).toBe(id);
    await expect.poll(media).toEqual({ src: null, network: 0, ready: 0 });

    // 播放列表里换了一个再重新打开：接的是换过去的那个
    const neighbour = () => page.evaluate(() => {
      const info = window.__posts.filter((p) => /player\.(open|update)/.test(p.type)).at(-1);
      return info.hasNext ? "player.next" : info.hasPrev ? "player.prev" : "";
    });
    await expect.poll(neighbour).not.toBe("");
    await emit(await neighbour(), {});
    const next = await opens(2);
    expect(next.videoId).not.toBe(id);
    await page.reload();
    const last = await opens(1);
    expect(last.videoId).toBe(next.videoId);
    expect(last.url).toBe(next.url);
  } finally {
    await cleanup();
  }
});
