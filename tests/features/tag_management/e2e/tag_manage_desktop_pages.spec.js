const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版标签管理 / 标签详情页（Fluent 页面，不是 Vant）。
 * - 测试步骤:
 *   1. 打开 /tags，用「添加」对话框新建一个标签。
 *   2. 在搜索框里搜到它，改名，再删除（删除确认框）。
 *   3. 切到「批量打标签」，能看到内容封面和标签选择。
 *   4. 打开 Action 标签详情，本地库里有内容卡片。
 * - 预期结果:
 *   1. 新建、改名、删除都反映在列表里，测试结束时不留下新标签。
 * - 历史变更:
 *   - 2026-12-10: 桌面版标签页改成自绘组件后新增。
 */
test("desktop tag pages create, rename, delete tags and show tag content", async ({ page }) => {
  const name = `桌面测试标签${Date.now() % 100000}`;
  const renamed = `${name}改`;

  await page.goto("/tags");
  await expect(page.getByRole("heading", { name: "标签管理" })).toBeVisible();

  await page.getByRole("button", { name: "添加" }).first().click();
  const addDialog = page.getByRole("dialog", { name: "添加标签" });
  await addDialog.getByLabel("标签名称").fill(name);
  await addDialog.getByRole("button", { name: "添加" }).click();
  await expect(addDialog).toBeHidden();

  const search = page.getByLabel("搜索标签", { exact: true });
  await search.fill(name);
  const row = page.getByTestId("tag-row").filter({ hasText: name });
  await expect(row).toHaveCount(1);
  await expect(page.getByTestId("tag-row")).toHaveCount(1);

  await row.hover();
  await row.getByTestId("tag-edit-inline").click();
  const editDialog = page.getByRole("dialog", { name: "编辑标签" });
  await editDialog.getByLabel("标签名称").fill(renamed);
  await editDialog.getByRole("button", { name: "保存" }).click();
  await expect(editDialog).toBeHidden();

  await search.fill(renamed);
  const renamedRow = page.getByTestId("tag-row").filter({ hasText: renamed });
  await expect(renamedRow).toHaveCount(1);
  await renamedRow.hover();
  await renamedRow.getByTestId("tag-delete-inline").click();
  const confirm = page.getByRole("dialog", { name: "删除标签" });
  await confirm.getByRole("button", { name: "删除" }).click();
  await expect(page.getByTestId("tag-row").filter({ hasText: renamed })).toHaveCount(0);
  await search.fill("");

  await page.getByRole("tab", { name: "批量打标签" }).click();
  await expect(page.getByRole("complementary", { name: "选择标签" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Action", exact: true })).toBeVisible();
  // 下次进来回到标签列表
  await page.getByRole("tab", { name: "漫画标签" }).click();

  await page.getByTestId("tag-row").filter({ hasText: "Action" }).click();
  await expect(page).toHaveURL(/\/tag\/tag_action/);
  await expect(page.getByRole("heading", { name: "Action" })).toBeVisible();
  await expect(page.getByTestId("tag-detail-card").first()).toBeVisible();
});
