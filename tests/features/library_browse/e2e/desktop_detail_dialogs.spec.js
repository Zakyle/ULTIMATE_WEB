const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面端详情页的对话框：编辑信息能用滚轮滚到底，更新按钮不贴着简介，滚到头时背后的页面不动。
 * - 测试步骤:
 *   1. 窗口较矮时打开视频、漫画的编辑信息，鼠标放在表单上滚滚轮，滚到底后继续滚。
 * - 预期结果:
 *   1. 对话框滚到底，背后的页面不动；视频的「按番号更新信息」和上面的简介隔开至少 12px。
 * - 历史变更:
 *   - 2026-12-28: 新增。
 */
const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";

const shot = async (page, name) => {
  if (process.env.E2E_SHOT_DIR) await page.screenshot({ path: `${process.env.E2E_SHOT_DIR}/${name}.png` });
};

async function firstId(request, url) {
  const { data } = await (await request.get(`${BACKEND_BASE_URL}/api/v1${url}`)).json();
  return (Array.isArray(data) ? data : data.items || data.comics)[0].id;
}

test.use({ viewport: { width: 1280, height: 620 } });

for (const [kind, url] of [
  ["video", "/video/list?paginate=1&summary=1&page=1&page_size=5"],
  ["comic", "/comic/list"],
]) {
  test(`${kind} edit dialog scrolls with the wheel`, async ({ page, request }) => {
    await page.goto(`/${kind}/${await firstId(request, url)}`);
    await page.getByTitle("编辑信息").click();
    const body = page.locator(".f-dialog__body");
    await expect(body).toBeVisible();
    // 等打开动画放完，不然量到的高度和鼠标位置都不准
    await page.waitForFunction(() => !document.querySelector(".f-dialog-enter-active"));
    const pageTop = () => page.evaluate(() => window.scrollY);
    const [room, before] = [await body.evaluate((el) => el.scrollHeight - el.clientHeight), await pageTop()];
    expect(room).toBeGreaterThan(20);
    await body.locator("input").nth(1).hover();
    await page.mouse.wheel(0, 2000);
    await expect.poll(() => body.evaluate((el) => el.scrollTop)).toBeGreaterThan(room - 2);
    await page.mouse.wheel(0, 2000);
    await page.waitForTimeout(300);
    expect(await pageTop()).toBe(before);
    await shot(page, `edit-${kind}-bottom`);
    if (kind !== "video") return;
    const refresh = body.getByRole("button", { name: "按番号更新信息" });
    const above = await body.locator(".ui-cell-group__body").last().boundingBox();
    expect((await refresh.boundingBox()).y - above.y - above.height).toBeGreaterThanOrEqual(12);
  });
}
