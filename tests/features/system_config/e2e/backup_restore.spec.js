const fs = require("fs");
const os = require("os");
const path = require("path");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护「备份与恢复」页：立即备份、另存到别的文件夹、恢复到某个时间。
 * - 测试步骤:
 *   1. 从「管理」进去，立即备份。
 *   2. 改掉数据，恢复刚才那份。
 *   3. 设置另存文件夹；手机版打开同一页。
 * - 预期结果: 恢复后数据回到备份时的样子，并多出一份「恢复前自动存的」；另存文件夹里有同样的备份。
 * - 历史变更:
 *   - 2026-12-24: 新增。
 */
const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const SHOTS = process.env.E2E_SHOT_DIR || "";
const KEY = "video:backup-page-e2e:1";

async function api(request, method, url, data) {
  const response = await request.fetch(`${BACKEND_BASE_URL}/api/v1${url}`, { method, data });
  const body = await response.json();
  expect(body.code, JSON.stringify(body)).toBe(200);
  return body.data;
}

test("backup now, restore, and copy to another folder", async ({ page, request }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const seconds = async () => (await api(request, "GET", `/video/positions?keys=${KEY}`)).items[KEY].seconds;
  await api(request, "PUT", "/video/position", { key: KEY, seconds: 11 });

  await page.goto("/mine");
  await page.getByRole("button", { name: /备份与恢复/ }).click();
  await expect(page).toHaveURL(/\/backup$/);
  await page.getByRole("button", { name: "立即备份" }).click();
  await expect(page.locator(".bk-row", { hasText: "手动" }).first()).toBeVisible();
  const name = (await api(request, "GET", "/backup/list")).snapshots.find((item) => item.kind === "manual").name;
  await api(request, "PUT", "/video/position", { key: KEY, seconds: 99 });

  await page.getByTestId(`backup-${name}`).getByRole("button", { name: "恢复" }).click();
  const dialog = page.getByRole("dialog");
  await expect(dialog).toContainText("漫画和视频文件不受影响");
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "backup-confirm.png") });
  await dialog.getByRole("button", { name: "恢复" }).click();
  await expect.poll(seconds).toBe(11);
  await expect(page.locator(".bk-row", { hasText: "恢复前自动存的" }).first()).toBeVisible({ timeout: 15000 });

  const extra = fs.mkdtempSync(path.join(os.tmpdir(), "ultimate-backup-e2e-"));
  try {
    await api(request, "PUT", "/backup/settings", { extra_dir: extra });
    const copies = fs.readdirSync(path.join(extra, "Ultimate备份", "normal"));
    expect(copies).toContain(name);
    await page.reload();
    await expect(page.locator(".bk-page")).toContainText(extra);
    await expect(page.getByTestId(`backup-${name}`)).toContainText("已另存");
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "backup-desktop.png") });

    await page.setViewportSize({ width: 390, height: 844 });
    await page.reload();
    await expect(page.locator(".backup-page")).toContainText("恢复前自动存的");
    await expect(page.getByPlaceholder("电脑上的文件夹，最好在另一块硬盘")).toHaveValue(extra);
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "backup-mobile.png") });
  } finally {
    await api(request, "PUT", "/backup/settings", { extra_dir: "" });
    fs.rmSync(extra, { recursive: true, force: true });
  }
});
