const fs = require("fs");
const path = require("path");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护失效文件自动弹窗：源文件被删后，不用进「文件夹同步」就会弹出清理窗口。
 * - 测试步骤:
 *   1. 导入两本漫画，删掉一本的源文件夹，打开首页。
 *   2. 关掉弹窗后刷新。
 *   （另）点筛选时焦点不进搜索框，Esc 仍能关闭。
 *   3. 再删掉另一本，回到窗口（触发重新检查）；在弹窗里选中这两本清理。
 * - 预期结果: 第 1 步弹窗列出被删的那本；第 2 步不再弹；第 3 步又弹出，清理后记录没了。
 * - 历史变更:
 *   - 2026-12-23: 新增。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const PNG_1X1_BASE64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII=";
const ROOT = path.join(__dirname, "../../../../tests/.runtime/e2e/sources/missing-prompt-e2e");
const SHOTS = process.env.E2E_SHOT_DIR || "";

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

test("opening the filter dialog does not focus its search box", async ({ page }) => {
  await page.goto("/library");
  await page.getByRole("button", { name: /^筛选/ }).first().click();
  const dialog = page.getByRole("dialog", { name: "筛选" });
  await expect(dialog).toBeVisible();
  await expect(dialog).toBeFocused();
  await page.waitForTimeout(400);
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "filter.png") });
  await page.keyboard.press("Escape");
  await expect(dialog).toHaveCount(0);
});

test("missing files prompt pops up on its own and again only for new ones", async ({ page, request }) => {
  test.setTimeout(60000);
  const titles = ["失效弹窗甲E2E", "失效弹窗乙E2E"];
  const folderOf = (title) => path.join(ROOT, "[作者S]", title);
  fs.rmSync(ROOT, { recursive: true, force: true });
  for (const title of titles) {
    fs.mkdirSync(folderOf(title), { recursive: true });
    for (let i = 1; i <= 2; i += 1) fs.writeFileSync(path.join(folderOf(title), `${i}.png`), Buffer.from(PNG_1X1_BASE64, "base64"));
  }
  const missingItems = async () =>
    (await api(request, "GET", "/local-library/missing?content_type=comic&refresh=1")).items.filter((item) => item.location.includes("missing-prompt-e2e"));
  const folder = await api(request, "POST", "/local-library/watch/folders", { content_type: "comic", path: ROOT });
  try {
    await api(request, "POST", `/local-library/watch/folders/${folder.id}/sync`);
    fs.rmSync(folderOf(titles[0]), { recursive: true, force: true });
    expect(await missingItems()).toHaveLength(1);

    const dialog = page.locator(".missing-dialog");
    await page.goto("/home");
    await expect(dialog).toBeVisible({ timeout: 10000 });
    await expect(dialog).toContainText(titles[0]);
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "missing.png") });
    await dialog.getByRole("button", { name: "关闭" }).click();
    await expect(dialog).toBeHidden();

    await page.reload();
    await page.waitForTimeout(6000);
    await expect(dialog).toBeHidden();

    fs.rmSync(folderOf(titles[1]), { recursive: true, force: true });
    expect(await missingItems()).toHaveLength(2);
    await page.goto("/library");
    await expect(dialog).toBeVisible({ timeout: 10000 });
    for (const title of titles) await dialog.locator(".missing-item", { hasText: title }).locator(".missing-title").click();
    await dialog.getByRole("button", { name: "删除选中" }).click();
    await page.getByRole("button", { name: "清理", exact: true }).click();
    await expect.poll(async () => (await missingItems()).length).toBe(0);
    await expect(page.locator(".library-page").getByText(titles[1])).toHaveCount(0);
  } finally {
    await request.delete(`${BACKEND_BASE_URL}/api/v1/local-library/watch/folders/${folder.id}`);
    fs.rmSync(ROOT, { recursive: true, force: true });
    const ids = (await missingItems()).map((item) => item.id);
    if (ids.length) await api(request, "POST", "/local-library/missing/cleanup", { content_type: "comic", ids });
  }
});
