const fs = require("fs");
const path = require("path");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护漫画同步文件夹的「调整分组」：同步后能手动改正作者 / 作品 / 标签的识别，以后同步沿用。
 * - 测试步骤:
 *   1. 建一个同步文件夹：[作者A]/1. 同人志/{作品1,作品2}、[作者A]/2. 画集/画集1，先自动同步一次。
 *   2. 在「文件夹同步」点「调整分组」，把「1. 同人志」所在层改成作品层，预览后保存并同步。
 *   3. 新分组下「1. 同人志」「2. 画集」各算一部，原来的三部列为不再是作品的旧条目，移到回收站。
 *   4. 文件夹显示「已手动」；恢复自动判断后标记清掉。
 * - 预期结果: 预览、保存、旧条目清理、恢复自动判断都按上面的结果走，不动磁盘上的文件。
 * - 历史变更:
 *   - 2026-12-18: 新增。
 */
test.use({ viewport: { width: 1440, height: 900 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const PNG_1X1_BASE64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII=";
const REPO_ROOT = path.resolve(__dirname, "../../../../");
const SOURCE_ROOT = path.join(REPO_ROOT, "tests", ".runtime", "e2e", "sources", "watch-layout-e2e");

function writePng(filePath) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, Buffer.from(PNG_1X1_BASE64, "base64"));
}

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

async function folderState(request, folderId) {
  const overview = await api(request, "GET", "/local-library/watch");
  return overview.folders.find((folder) => folder.id === folderId);
}

test("watch folder comic layout can be corrected by hand", async ({ page, request }) => {
  fs.rmSync(SOURCE_ROOT, { recursive: true, force: true });
  writePng(path.join(SOURCE_ROOT, "[作者A]", "1. 同人志", "作品1", "001.png"));
  writePng(path.join(SOURCE_ROOT, "[作者A]", "1. 同人志", "作品2", "001.png"));
  writePng(path.join(SOURCE_ROOT, "[作者A]", "2. 画集", "画集1", "001.png"));

  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: "comic", path: SOURCE_ROOT });
  let trashed = [];
  try {
    const synced = await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`);
    expect(synced.imported).toBe(3);

    await page.goto("/import?tab=sync");
    const row = page.locator("li", { hasText: "watch-layout-e2e" });
    await row.getByRole("button", { name: "调整分组" }).click();

    const editor = page.locator(".comic-local-import-page");
    await expect(editor.getByRole("heading", { name: "调整同步分组" })).toBeVisible();
    const tagRow = editor.locator(".tree-row", { hasText: "1. 同人志" });
    // 自动判断：分类文件夹记成标签，里面的子目录才是作品
    await expect(tagRow).toContainText("标签目录");

    await editor.getByRole("button", { name: "标记为作品层" }).click();
    await tagRow.click();
    await expect(tagRow).toContainText("作品目录");

    await editor.getByRole("button", { name: "预览作品" }).click();
    await expect(editor.getByText("按当前标记共 2 部作品")).toBeVisible();
    await expect(editor.locator(".layout-preview .layout-item", { hasText: "[作者A]\\1. 同人志" })).toContainText("同人志");

    const saved = page.waitForResponse((response) => response.url().includes("/comic-layout") && response.request().method() === "POST" && !response.url().includes("preview"));
    await editor.getByRole("button", { name: "保存并同步" }).click();
    const result = (await (await saved).json()).data;
    expect(result.imported).toBe(2);
    expect(result.stale.map((item) => item.source.replace(/\\/g, "/")).sort()).toEqual([
      "[作者A]/1. 同人志/作品1",
      "[作者A]/1. 同人志/作品2",
      "[作者A]/2. 画集/画集1",
    ]);
    trashed = result.stale.map((item) => item.id);

    await expect(editor.locator(".stale-item")).toHaveCount(3);
    await editor.getByRole("button", { name: "移到回收站（3）" }).click();
    await expect(editor.locator(".stale-item")).toHaveCount(0);
    expect(fs.existsSync(path.join(SOURCE_ROOT, "[作者A]", "1. 同人志", "作品1", "001.png"))).toBe(true);

    expect((await folderState(request, folder.id)).custom_layout).toBe(true);
    // 重新打开时显示保存过的标记
    await expect(editor.locator(".tree-row", { hasText: "1. 同人志" })).toContainText("作品目录");

    await editor.getByRole("button", { name: "恢复自动判断" }).click();
    await page.getByRole("button", { name: "确定", exact: true }).last().click();
    await expect.poll(async () => (await folderState(request, folder.id)).custom_layout).toBe(false);

    await editor.getByRole("button", { name: "返回" }).click();
    await expect(page.locator("li", { hasText: "watch-layout-e2e" })).toBeVisible();
  } finally {
    await api(request, "DELETE", `/local-library/watch/folders/${folder.id}`);
    if (trashed.length) await api(request, "DELETE", "/comic/trash/batch-delete", { comic_ids: trashed });
    fs.rmSync(SOURCE_ROOT, { recursive: true, force: true });
    const missing = await api(request, "GET", "/local-library/missing?content_type=comic&refresh=1");
    const ids = missing.items.filter((item) => item.location.includes("watch-layout-e2e")).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "comic", ids });
  }
});
