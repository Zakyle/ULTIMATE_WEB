const path = require("path");

const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护漫画书签：存在电脑上，各设备共用。
 * - 测试步骤:
 *   1. 桌面版按 B 给当前页加书签，工具栏按钮、进度条、缩略图上有标记；刷新后还在。
 *   2. 缩略图面板切到「书签」，点了跳过去，能单独去掉一个。
 *   3. 双页时当前页是一对，任一页有书签都算有，去掉时一起去掉。
 *   4. 没保存成功时提示，不显示成已加。
 *   5. 手机版菜单上的书签按钮；预览库的阅读器也有。
 *   6. 接口拒绝不对的参数；漫画永久删除后书签跟着删。
 * - 历史变更:
 *   - 2026-12-29: 新增漫画书签。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const BACKEND_BASE_URL = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const COMIC_ID = "CA100003";
const SHOTS = process.env.E2E_SHOT_DIR || "";
const url = `${BACKEND_BASE_URL}/api/v1/comic/bookmarks`;

async function shot(page, name) {
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${name}.png`) });
}

async function pagesOf(request, comicId = COMIC_ID) {
  const body = await (await request.get(url, { params: { comic_id: comicId } })).json();
  return body.data.items.map((item) => item.page);
}

async function setMark(request, page, on, comicId = COMIC_ID) {
  const response = await request.put(url, { data: { comic_id: comicId, page, on } });
  expect(response.ok()).toBeTruthy();
}

async function clearMarks(request, comicId = COMIC_ID) {
  for (const page of await pagesOf(request, comicId)) await setMark(request, page, false, comicId);
}

async function showToolbar(page) {
  await expect(page.locator(".comic-image").first()).toBeVisible();
  const top = page.locator(".rdc-top");
  if (!(await top.isVisible().catch(() => false))) await page.keyboard.press("m");
  await expect(top).toBeVisible();
}

const pageNo = (page) => page.locator(".rdc-bottom .rdc-page").first();

test.beforeEach(async ({ request }) => clearMarks(request));
test.afterEach(async ({ request }) => clearMarks(request));

test("bookmarks are added with B, survive a refresh and jump from the thumbnails", async ({ page, request }) => {
  await setMark(request, 4, true);
  await page.goto(`/reader/${COMIC_ID}?page=1`);
  await showToolbar(page);
  await expect(page.locator(".rdc-mark")).toHaveCount(1);
  const add = page.getByRole("button", { name: "给这一页加书签" });
  await expect(add).toHaveAttribute("aria-pressed", "false");
  await page.keyboard.press("b");
  const remove = page.getByRole("button", { name: "去掉这一页的书签" });
  await expect(remove).toHaveAttribute("aria-pressed", "true");
  await expect(page.locator(".rdc-mark")).toHaveCount(2);
  await shot(page, "bookmark-toolbar");
  expect(await pagesOf(request)).toEqual([1, 4]);

  await page.reload();
  await showToolbar(page);
  await expect(remove).toBeVisible();

  await page.keyboard.press("t");
  const panel = page.locator(".reader-panel").last();
  await expect(panel.locator(".reader-thumb")).toHaveCount(5);
  await expect(panel.locator(".reader-thumb.is-marked")).toHaveCount(2);
  await shot(page, "bookmark-thumbs-all");
  await panel.getByRole("tab", { name: "书签 2" }).click();
  await expect(panel.locator(".reader-thumb")).toHaveCount(2);
  await shot(page, "bookmark-thumbs-marked");
  await panel.getByRole("button", { name: "去掉第 1 页的书签" }).click();
  await expect(panel.locator(".reader-thumb")).toHaveCount(1);
  expect(await pagesOf(request)).toEqual([4]);
  await panel.getByRole("button", { name: "跳到第 4 页" }).click();
  await showToolbar(page);
  await expect(pageNo(page)).toHaveText("4");
  await expect(remove).toBeVisible();
  await remove.click();
  await expect(add).toBeVisible();
  expect(await pagesOf(request)).toEqual([]);

  // 一个都没有时说怎么加
  await page.keyboard.press("t");
  await panel.getByRole("tab", { name: "书签 0" }).click();
  await expect(panel).toContainText("还没有书签");
});

test("a bookmark on either page of a spread counts for the spread", async ({ page, request }) => {
  await setMark(request, 4, true);
  await page.addInitScript(() => {
    localStorage.setItem("comic_config", JSON.stringify({ defaultPageMode: "left_right" }));
  });
  await page.goto(`/reader/${COMIC_ID}?page=1`);
  await showToolbar(page);
  const double = page.getByRole("button", { name: "双页" });
  if ((await double.getAttribute("aria-pressed")) !== "true") await double.click();
  await page.locator(".rdc-slider").evaluate((el) => {
    el.value = "4";
    el.dispatchEvent(new Event("change", { bubbles: true }));
  });
  await expect(pageNo(page)).toHaveText(/4/);
  const label = await pageNo(page).textContent();
  expect(label).toContain("-");
  await page.getByRole("button", { name: "去掉这一页的书签" }).click();
  await expect(page.getByRole("button", { name: "给这一页加书签" })).toBeVisible();
  expect(await pagesOf(request)).toEqual([]);
});

test("a failed save is reported and not shown as added", async ({ page, request }) => {
  await page.goto(`/reader/${COMIC_ID}?page=1`);
  await showToolbar(page);
  await page.route("**/api/v1/comic/bookmarks", (route) => (route.request().method() === "PUT"
    ? route.fulfill({ status: 500, json: { code: 500, msg: "服务器内部错误" } }) : route.fallback()));
  await page.keyboard.press("b");
  await expect(page.getByText("服务器内部错误")).toBeVisible();
  await expect(page.getByRole("button", { name: "给这一页加书签" })).toBeVisible();
  expect(await pagesOf(request)).toEqual([]);
});

test("the api rejects bad input", async ({ request }) => {
  for (const data of [{ comic_id: COMIC_ID, page: 0, on: true }, { comic_id: "", page: 1, on: true }, { comic_id: COMIC_ID, page: 1 }, { comic_id: COMIC_ID, page: 1, on: "yes" }]) {
    expect((await (await request.put(url, { data })).json()).code).toBe(400);
  }
  expect((await (await request.get(url)).json()).code).toBe(400);
});

test("preview comics have bookmarks too and lose them when deleted for good", async ({ page, request }) => {
  const id = "CA910077";
  const api = `${BACKEND_BASE_URL}/api/v1/recommendation`;
  await request.delete(`${api}/delete`, { params: { recommendation_id: id } });
  const added = await request.post(`${api}/add`, {
    data: { id, title: "书签预览E2E", author: "Bot", total_page: 3, current_page: 1, cover_path: "/static/cover/CA/100001.png", tag_ids: [] },
  });
  expect(added.ok()).toBeTruthy();
  const picture = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII=", "base64");
  await page.route("**/recommendation/cache/status**", (route) => route.fulfill({
    json: { code: 200, data: { is_cached: true, cached_pages: [1, 2, 3], total_page: 3, status: "completed" } },
  }));
  await page.route("**/recommendation/cache/image**", (route) => route.fulfill({ contentType: "image/png", body: picture }));
  await page.goto(`/recommendation-reader/${id}?page=1`);
  await expect(page.locator(".comic-reader")).toBeVisible();
  await expect.poll(async () => {
    await page.keyboard.press("b");
    await page.waitForTimeout(400);
    return (await pagesOf(request, id)).length;
  }).toBe(1);
  await request.put(`${api}/trash/move`, { data: { recommendation_id: id } });
  await request.delete(`${api}/trash/delete`, { params: { recommendation_id: id } , data: { recommendation_id: id } });
  await expect.poll(() => pagesOf(request, id)).toEqual([]);
});

test.describe("phone", () => {
  test.use({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });

  test("the mobile menu has a bookmark button", async ({ page, request }) => {
    await page.goto(`/reader/${COMIC_ID}?page=2`);
    await expect(page.locator(".comic-image").first()).toBeVisible();
    const button = page.locator(".bookmark-switch");
    if (!(await button.isVisible().catch(() => false))) await page.touchscreen.tap(195, 420);
    await expect(button).toBeVisible();
    await shot(page, "bookmark-mobile-off");
    await button.click();
    await expect(button).toHaveClass(/is-on/);
    await shot(page, "bookmark-mobile-on");
    expect(await pagesOf(request)).toHaveLength(1);
    await button.click();
    await expect(button).not.toHaveClass(/is-on/);
    expect(await pagesOf(request)).toEqual([]);
  });
});
