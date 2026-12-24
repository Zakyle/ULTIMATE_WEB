const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const { test, expect, removeDir } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护文件夹形式的分集：文件夹上显示上次看到第几集，点了接着放，各设备共用。
 * - 测试步骤:
 *   1. 一个文件夹里放「第一季」三集，另一台设备看到第 2 集 20 秒。
 *   2. 打开普通视频，看最外层、下一层、文件夹里面的提示；点「上次看到第 2 集」。
 *   3. 看完第 2 集后回到文件夹；另一台设备看完第 3 集后回到窗口。
 * - 预期结果: 第 2 步从 20 秒接着放；第 3 步先变成「接着看第 3 集」，再变成「已看到最后一集」。
 * - 历史变更:
 *   - 2026-12-24: 新增。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const ROOT = path.join(__dirname, "../../../../tests/.runtime/e2e/sources/folder-resume-e2e");
const SHOTS = process.env.E2E_SHOT_DIR || "";
const hasFfmpeg = spawnSync("ffmpeg", ["-version"]).status === 0;

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

test("folder shows the last watched episode and resumes it", async ({ page, request }) => {
  test.skip(!hasFfmpeg, "没有 ffmpeg，生成不了测试视频");
  test.setTimeout(90000);
  const season = path.join(ROOT, "第一季");
  fs.rmSync(ROOT, { recursive: true, force: true });
  fs.mkdirSync(season, { recursive: true });
  for (const n of [1, 2, 3]) {
    execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", `color=c=${["red", "green", "blue"][n - 1]}:s=160x90:r=5:d=60`, "-c:v", "libvpx", "-g", "5", path.join(season, `续看E2E ${n}.webm`)]);
  }
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: "video", path: ROOT, video_kind: "general" });
  try {
    await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`);
    const list = (await api(request, "GET", "/video/list?paginate=1&summary=1&page=1&page_size=200")).items;
    const ids = [1, 2, 3].map((n) => list.find((item) => item.title.includes(`续看E2E ${n}`)).id);
    const watch = (n, seconds) => api(request, "PUT", "/video/position", { key: `video:${ids[n - 1]}:1`, seconds });
    await watch(2, 20);

    await page.goto("/library");
    await page.getByRole("tab", { name: /^视频$/ }).or(page.getByRole("button", { name: /^视频$/ })).first().click();
    await page.getByRole("tab", { name: /^普通视频/ }).click();
    const tile = (name) => page.locator(".folder-tile", { has: page.locator(".folder-tile__name", { hasText: name }) });
    await expect(tile("folder-resume-e2e").locator(".last-watched")).toHaveText("第一季 · 上次看到第 2 集");
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "folder-root.png") });
    await tile("folder-resume-e2e").locator(".folder-tile__open").click();
    await expect(tile("第一季").locator(".last-watched")).toHaveText("上次看到第 2 集");
    await tile("第一季").locator(".folder-tile__open").click();
    const bar = page.locator(".folder-crumbs .last-watched");
    await expect(bar).toHaveText("上次看到第 2 集");
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "folder-inside.png") });

    await bar.click();
    await expect(page).toHaveURL(new RegExp(`/video/${ids[1]}`));
    await page.waitForFunction(() => document.querySelector("video")?.readyState >= 1, null, { timeout: 20000 });
    await expect.poll(() => page.evaluate(() => document.querySelector("video").currentTime)).toBeGreaterThanOrEqual(20);
    // 放到结尾附近停下，算看完
    await page.evaluate(async () => {
      const el = document.querySelector("video");
      el.muted = true;
      el.currentTime = 58;
      await new Promise((resolve) => el.addEventListener("seeked", resolve, { once: true }));
      el.pause();
    });
    await page.goBack();
    await expect(bar).toHaveText("接着看第 3 集");

    await watch(3, 0);
    await page.evaluate(() => window.dispatchEvent(new Event("focus")));
    await expect(page.locator(".folder-crumbs .last-watched.is-done")).toHaveText("已看到最后一集");
  } finally {
    await page.goto("about:blank");
    await request.delete(`${BACKEND_BASE_URL}/api/v1/local-library/watch/folders/${folder.id}`);
    await removeDir(ROOT);
    const missing = (await api(request, "GET", "/local-library/missing?content_type=video&refresh=1")).items;
    const gone = missing.filter((item) => item.location.includes("folder-resume-e2e")).map((item) => item.id);
    if (gone.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "video", ids: gone });
  }
});
