const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护作者订阅的「搜索用名」：列表显示原名，去来源网站搜索时用填的名字。
 * - 测试步骤:
 *   1. 搜过但没作品的订阅给出填写入口；保存后重新搜索并显示作品，名字不变。
 *   2. 作者详情页同样能填；插件或网络出错时不提示改名。
 *   3. 添加订阅时可以一起填；手机版入口可用。
 *   4. 没填时显示库里的别名，并写明搜过哪些名字。
 *   5. 真实后端能保存、清空搜索用名，标签链接会换成搜索语法，过长时拒绝。
 * - 历史变更:
 *   - 2026-12-21: 新增。
 */
const API = process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010";
const NAME = "日文名";
const SEARCH = 'group:"romaji$"';
const ok = (data) => ({ json: { code: 200, msg: "成功", data } });

// 只有搜索用名填对了才搜得到作品
async function mockAuthorApi(page, initial = {}) {
  const state = { author: { id: "a1", name: NAME, search_name: "", search_state: "empty", new_work_count: 0, ...initial }, calls: [] };
  const search = () => {
    if (state.author.search_state !== "failed") state.author.search_state = state.author.search_name === SEARCH ? "ok" : "empty";
    const found = state.author.search_state === "ok";
    state.author.last_work_title = found ? "Found Work" : "";
    return found ? [{ id: "w1", title: "Found Work", author: NAME, platform: "EH", cover_url: "" }] : [];
  };
  await page.addInitScript(() => window.localStorage.setItem("app_mode", "comic"));
  await page.route("**/api/v1/author/list", (route) => route.fulfill(ok(state.author ? [state.author] : [])));
  await page.route("**/api/v1/author/search-name", (route) => {
    const body = route.request().postDataJSON();
    state.calls.push(body);
    state.author = { ...state.author, search_name: body.search_name, search_state: "never" };
    const { search_state, ...data } = state.author;
    return route.fulfill(ok(data));
  });
  await page.route("**/api/v1/author/check-updates", (route) => {
    search();
    return route.fulfill(ok({ updated_authors: [], total_new_works: 0 }));
  });
  await page.route("**/api/v1/author/works/**", (route) => {
    const cacheOnly = route.request().url().includes("cache_only=true");
    const works = cacheOnly && state.author.search_state !== "ok" ? [] : search();
    return route.fulfill(ok({ works, total: works.length, has_more: false, search_state: state.author.search_state }));
  });
  return state;
}

test.describe("desktop", () => {
  test.use({ viewport: { width: 1280, height: 800 } });

  test("empty subscription can be fixed with a search name from the list", async ({ page }) => {
    const state = await mockAuthorApi(page);
    await page.goto("/subscribe");
    const card = page.getByTestId("subscription-author-card");
    await card.getByRole("button", { name: "没搜到作品，填搜索用名" }).click();
    const dialog = page.getByRole("dialog");
    await expect(dialog).toContainText(NAME);
    await dialog.getByRole("textbox").fill(SEARCH);
    await dialog.getByRole("button", { name: "保存并搜索" }).click();

    await expect(dialog).toBeHidden();
    await expect(card).toContainText("Found Work");
    await expect(card.getByRole("heading", { name: NAME })).toBeVisible();
    expect(state.calls).toEqual([{ author_id: "a1", search_name: SEARCH }]);

    // 已经填过的可以从菜单里改，框里带着原来的值；没改就不重新搜索
    await card.click({ button: "right" });
    await page.getByRole("menuitem", { name: "搜索用名…" }).click();
    await expect(dialog.getByRole("textbox")).toHaveValue(SEARCH);
    await dialog.getByRole("button", { name: "取消" }).click();
    await expect(dialog).toBeHidden();
  });

  test("creator page offers the search name and searches again after saving", async ({ page }) => {
    await mockAuthorApi(page);
    await page.goto(`/creator/${encodeURIComponent(NAME)}`);
    await expect(page.getByText(`用「${NAME}」没有搜到作品`)).toBeVisible();
    await page.getByRole("button", { name: "填搜索用名" }).click();
    const dialog = page.getByRole("dialog");
    await dialog.getByRole("textbox").fill(SEARCH);
    await page.keyboard.press("Enter");
    await expect(dialog).toBeHidden();
    await expect(page.getByRole("checkbox")).toHaveCount(1);
    await expect(page.getByText(`搜索用名：${SEARCH}`)).toBeVisible();
    await expect(page.getByRole("heading", { level: 1, name: NAME })).toBeVisible();
  });

  test("a failed search is not blamed on the name", async ({ page }) => {
    await mockAuthorApi(page, { search_state: "failed" });
    await page.goto("/subscribe");
    const card = page.getByTestId("subscription-author-card");
    await expect(card).toContainText("上次没查成");
    await expect(card.getByRole("button", { name: /填搜索用名/ })).toHaveCount(0);
    await page.goto(`/creator/${encodeURIComponent(NAME)}`);
    await expect(page.getByText("没查成", { exact: true })).toBeVisible();
  });

  test("library aliases are shown and named in the empty hint", async ({ page }) => {
    await mockAuthorApi(page, { aliases: ["别名"], search_terms: [NAME, "别名"] });
    await page.goto(`/creator/${encodeURIComponent(NAME)}`);
    await expect(page.getByText("别名：别名")).toBeVisible();
    await expect(page.getByText(`用「${NAME}」「别名」没有搜到作品`)).toBeVisible();
    await page.getByRole("button", { name: "填搜索用名" }).click();
    await expect(page.getByRole("dialog")).toContainText(`搜「${NAME}、别名」的作品时用`);
  });

  test("search name can be given when subscribing", async ({ page }) => {
    await mockAuthorApi(page, { search_state: "ok" });
    let body = null;
    await page.route("**/api/v1/author/subscribe", (route) => {
      body = route.request().postDataJSON();
      return route.fulfill(ok({ id: "a2", ...body }));
    });
    await page.goto("/subscribe");
    await page.getByRole("button", { name: "添加" }).first().click();
    const dialog = page.getByRole("dialog");
    await dialog.getByRole("textbox").nth(0).fill("新作者");
    await dialog.getByRole("textbox").nth(1).fill(SEARCH);
    await dialog.getByRole("button", { name: "订阅" }).click();
    await expect(dialog).toBeHidden();
    expect(body).toEqual({ name: "新作者", search_name: SEARCH });
  });
});

test.describe("mobile", () => {
  test.use({ viewport: { width: 390, height: 844 } });

  test("search name works in the phone layout", async ({ page }) => {
    await mockAuthorApi(page);
    await page.goto("/subscribe");
    await page.getByRole("button", { name: "没搜到作品，点这里填搜索用名" }).click();
    const dialog = page.getByRole("dialog").filter({ hasText: "保存并搜索" });
    await dialog.locator("input").fill(SEARCH);
    await dialog.getByRole("button", { name: "保存并搜索" }).click();
    await expect(dialog).toBeHidden();
    await expect(page.getByTestId("subscription-author-card")).toContainText("Found Work");

    await page.goto(`/creator/${encodeURIComponent(NAME)}`);
    await expect(page.getByRole("button", { name: `搜索用名：${SEARCH}` })).toBeVisible();
  });
});

test("backend stores, clears and limits the search name", async ({ page }) => {
  const post = async (path, data) => (await page.request.post(`${API}/api/v1/author/${path}`, { data })).json();
  const name = `E2E-Author-${Date.now()}`;
  const created = await post("subscribe", { name, search_name: ` ${SEARCH} ` });
  const id = created.data.id;
  const listed = async () => (await (await page.request.get(`${API}/api/v1/author/list`)).json()).data.find((a) => a.id === id);
  try {
    expect(await listed()).toMatchObject({ name, search_name: SEARCH, search_state: "never" });
    const linked = await post("search-name", { author_id: id, search_name: "[yac | yagino mekichi](https://e-hentai.org/tag/artist:yac); second" });
    expect(linked.data.search_name).toBe('artist:"yac$"; second');
    expect((await listed()).search_terms).toEqual(['artist:"yac$"', "second"]);
    expect((await post("search-name", { author_id: id, search_name: "x".repeat(201) })).code).toBe(400);
    expect((await post("search-name", { author_id: id, search_name: "" })).code).toBe(200);
    expect((await listed()).search_name).toBe("");
    expect((await post("search-name", { author_id: "missing", search_name: "x" })).code).toBe(400);
  } finally {
    await page.request.delete(`${API}/api/v1/author/unsubscribe`, { data: { author_id: id } });
  }
});
