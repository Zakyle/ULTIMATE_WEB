const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护「打开视频详情页不偷跑流量」：预览视频要点了播放才下载，出门用移动数据时不会每看一个详情页就下好几 MB。
 * - 测试步骤:
 *   1. 给一部影片的详情配上预览视频（mp4、m3u8 各一次），打开详情页等一会儿。
 *   2. 点预览视频的播放。
 * - 预期结果:
 *   1. 没点之前不请求视频内容，m3u8 连播放列表也不取。
 *   2. 点了之后开始下载。
 *   3. App 里设置页有「流量」一组，选的提前缓冲会存下来并交给原生播放器；浏览器里没有这一组。
 *   4. 详情页里直接换到另一个视频（不经播放列表），页面跟着换，脚本不报错。
 * - 历史变更:
 *   - 2026-12-28: 新增。
 */
const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";

for (const type of ["mp4", "m3u8"]) {
  test(`preview video (${type}) is downloaded only after play`, async ({ page, request }) => {
    const list = await (await request.get(`${BACKEND_BASE_URL}/api/v1/video/list?paginate=1&summary=1&page=1&page_size=1`)).json();
    const id = (list.data.items || list.data)[0].id;
    await page.route("**/v1/video/detail?*", async (route) => {
      const response = await route.fetch();
      const body = await response.json();
      const url = `/media/traffic-e2e/preview.${type}`;
      Object.assign(body.data, { video_kind: "movie", preview_video: "", preview_video_local: url });
      if (body.data.playback) body.data.playback.preview = { available: true, assets: [{ key: "preview_local", label: "本地预览", url, origin: "local" }] };
      await route.fulfill({ response, json: body });
    });
    const content = [];
    await page.route("**/media/traffic-e2e/**", (route) => {
      content.push(route.request().url());
      if (route.request().url().includes(".m3u8")) {
        return route.fulfill({ contentType: "application/vnd.apple.mpegurl", body: "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:10\n#EXTINF:10,\n0.ts\n#EXTINF:10,\n1.ts\n#EXT-X-ENDLIST\n" });
      }
      return route.fulfill({ contentType: "video/mp4", body: Buffer.alloc(1024) });
    });
    await page.goto(`/video/${id}`);
    const video = page.locator(".preview-video-player");
    await expect(video).toBeAttached();
    await expect.poll(() => video.evaluate((el) => el.getAttribute("src") || "")).not.toBe("");
    await page.waitForTimeout(1500);
    expect(content).toEqual([]);
    await video.evaluate((el) => { el.play().catch(() => {}); });
    await expect.poll(() => content.some((url) => /\.(ts|mp4)/.test(url))).toBe(true);
  });
}

test("buffer setting is offered in the app only and is kept", async ({ browser, baseURL }) => {
  const context = await browser.newContext({ baseURL, viewport: { width: 390, height: 800 }, hasTouch: true, isMobile: true });
  try {
    const plain = await context.newPage();
    await plain.goto("/config?tab=video");
    await expect(plain.getByText("画面与操作")).toBeVisible();
    await expect(plain.getByText("提前缓冲")).toHaveCount(0);

    const page = await context.newPage();
    await page.addInitScript(() => {
      window.UltimateAndroid = { setTheme() {}, keyboardOverlay() {}, features: () => "player,window,reader", post() {} };
    });
    await page.goto("/config?tab=video");
    await page.getByText("提前缓冲").scrollIntoViewIfNeeded();
    if (process.env.E2E_SHOT_DIR) await page.screenshot({ path: `${process.env.E2E_SHOT_DIR}/traffic-setting.png` });
    await expect(page.getByText("移动数据下拖动时画面跟手")).toBeVisible();
    await page.getByText("提前缓冲").click();
    await page.getByText("2 分钟", { exact: true }).click();
    await expect.poll(() => page.evaluate(() => JSON.parse(localStorage.getItem("ultimate.player.prefs")).bufferAhead)).toBe("120");
  } finally {
    await context.close();
  }
});

test("going straight from one video to another loads the new one", async ({ page, request }) => {
  const list = await (await request.get(`${BACKEND_BASE_URL}/api/v1/video/list?paginate=1&summary=1&page=1&page_size=2`)).json();
  const [first, second] = list.data.items || list.data;
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  await page.goto(`/video/${first.id}`);
  await expect(page.getByText(first.title).first()).toBeVisible();
  await page.evaluate((id) => document.querySelector("#app").__vue_app__.config.globalProperties.$router.push(`/video/${id}`), second.id);
  await expect(page.locator(".detail-content").getByText(second.title).first()).toBeVisible();
  expect(errors).toEqual([]);
});
