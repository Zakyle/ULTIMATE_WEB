const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版回收站（Fluent 封面墙，不是 Vant 列表）。
 * - 测试步骤:
 *   1. 回收站接口用假数据（别的回收站用例会并行改真实数据）。
 *   2. 打开 /trash，卡片出现；单击选中后底部命令栏显示「已选 1 项」，Esc 取消选择。
 *   3. 悬停卡片点「恢复」。
 * - 预期结果:
 *   1. 发出带正确编号的恢复请求，卡片从回收站消失。
 * - 历史变更:
 *   - 2026-12-10: 桌面版回收站改成自绘组件后新增。
 */
function ok(data) {
  return { status: 200, contentType: "application/json", body: JSON.stringify({ code: 200, msg: "成功", data }) };
}

test("desktop trash page selects and restores a trashed comic", async ({ page }) => {
  let trashItems = [{ id: "TRASHD01", title: "Desktop Trash Comic", cover_path: "/static/mock/trash-d01.jpg" }];
  let restoredId = "";

  await page.route("**/api/v1/comic/trash/list**", (route) => route.fulfill(ok(trashItems)));
  await page.route("**/api/v1/recommendation/trash/list**", (route) => route.fulfill(ok([])));
  await page.route("**/api/v1/comic/trash/restore**", async (route) => {
    restoredId = JSON.parse(route.request().postData() || "{}").comic_id || "";
    trashItems = trashItems.filter((item) => item.id !== restoredId);
    await route.fulfill(ok({ id: restoredId }));
  });

  await page.goto("/trash");
  const card = page.getByTestId("trash-card").filter({ hasText: "Desktop Trash Comic" });
  await expect(card).toHaveCount(1);

  await card.click();
  await expect(page.getByText("已选 1 项")).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(page.getByText("已选 1 项")).toBeHidden();

  await card.hover();
  await card.getByRole("button", { name: "恢复" }).click();
  await expect.poll(() => restoredId).toBe("TRASHD01");
  await expect(card).toHaveCount(0);
});
