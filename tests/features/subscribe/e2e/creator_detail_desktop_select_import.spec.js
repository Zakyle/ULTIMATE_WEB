const { test, expect } = require("../../../shared/e2e_helpers");

// 桌面版作者详情：作品墙、点选作品、底部命令栏导入到本地库
test.use({ viewport: { width: 1280, height: 800 } });

const AUTHOR = { id: "author-mock-1", name: "Mock Creator", last_work_title: "", new_work_count: 0 };
const WORKS = [1, 2, 3].map((n) => ({
  id: `mock-work-${n}`,
  title: `Mock Work ${n}`,
  author: AUTHOR.name,
  platform: "comic_alpha",
  cover_url: "",
}));

test("desktop creator page selects works and imports them to the local library", async ({ page }) => {
  await page.addInitScript(() => {
    window.localStorage.setItem("app_mode", "comic");
  });
  const importRequests = [];

  await page.route("**/api/v1/author/list", (route) =>
    route.fulfill({ json: { code: 200, msg: "成功", data: [AUTHOR] } }),
  );
  await page.route("**/api/v1/author/works/**", (route) =>
    route.fulfill({ json: { code: 200, msg: "成功", data: { works: WORKS, total: WORKS.length, has_more: false } } }),
  );
  await page.route("**/api/v1/comic/import/async", (route) => {
    importRequests.push(route.request().postDataJSON());
    return route.fulfill({ json: { code: 200, msg: "成功", data: { task_id: "mock-task" } } });
  });

  await page.goto(`/creator/${encodeURIComponent(AUTHOR.name)}`);
  await expect(page.getByRole("heading", { name: AUTHOR.name })).toBeVisible();
  await expect(page.getByText("已订阅")).toBeVisible();

  const cards = page.getByRole("checkbox");
  await expect(cards).toHaveCount(3);
  await cards.nth(0).click();
  await cards.nth(2).click();
  await expect(cards.nth(0)).toHaveAttribute("aria-checked", "true");
  await expect(cards.nth(1)).toHaveAttribute("aria-checked", "false");

  const commandBar = page.getByRole("toolbar", { name: "导入选中的作品" });
  await expect(commandBar).toContainText("已选 2 项");
  await commandBar.getByRole("button", { name: "导入到本地库" }).click();

  await expect.poll(() => importRequests.length).toBe(1);
  expect(importRequests[0]).toMatchObject({
    import_type: "by_list",
    target: "home",
    platform: "comic_alpha",
    item_ids: ["mock-work-1", "mock-work-3"],
    content_type: "comic",
  });
  await expect(commandBar).toBeHidden();

  // Ctrl+A 全选本页，Esc 清除
  await page.keyboard.press("Control+a");
  await expect(page.getByRole("toolbar", { name: "导入选中的作品" })).toContainText("已选 3 项");
  await page.keyboard.press("Escape");
  await expect(page.getByRole("toolbar", { name: "导入选中的作品" })).toBeHidden();
});
