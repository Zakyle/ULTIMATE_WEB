const {
  test,
  expect,
  startApiRequestRecorder,
  hasApiCall,
} = require("../../../shared/e2e_helpers");

// 桌面版设置页（Fluent 设置卡片）：默认 1280x720 视口走桌面界面
test("desktop settings page updates page mode, reader prefs and single-page mode", async ({ page }) => {
  const apiRequests = startApiRequestRecorder(page);

  await page.goto("/config");
  await page.getByRole("tab", { name: "漫画" }).click();
  await expect(page).toHaveURL(/\/config\?tab=comic$/);

  // 下拉：默认翻页模式换成另一个，再换回原来的值（不改动其它用例依赖的种子数据）
  const PAGE_MODES = { "上下翻页": "up_down", "左→右翻页": "left_right" };
  const combo = page.getByRole("button", { name: "默认翻页模式" });
  await expect(combo).not.toHaveText("");
  const original = (await combo.innerText()).replace(/[\uE000-\uF8FF]/g, "").trim(); // 去掉下拉箭头图标字符
  const other = original === "上下翻页" ? "左→右翻页" : "上下翻页";
  await combo.click();
  await page.getByRole("menuitem", { name: other }).click();
  await expect(combo).toContainText(other);
  await combo.click();
  await page.getByRole("menuitem", { name: original }).click();
  await expect(combo).toContainText(original);

  // 本机阅读偏好（FPrefList 里的下拉）
  await page.locator('[data-pref="background"]').getByRole("button").click();
  await page.getByRole("menuitem", { name: "护眼" }).click();
  await expect(page.locator('[data-pref="background"]').getByRole("button")).toContainText("护眼");
  await expect
    .poll(() => page.evaluate(() => JSON.parse(localStorage.getItem("ultimate.reader.prefs") || "{}").background))
    .toBe("sepia");

  // 单页浏览开关
  const singlePage = page.locator(".f-setting", { hasText: "单页浏览" }).getByRole("switch");
  const singleBefore = await singlePage.isChecked();
  await singlePage.click({ force: true });
  await expect(singlePage).toBeChecked({ checked: !singleBefore });
  await expect
    .poll(() => hasApiCall(apiRequests, (item) => item.method === "PUT" && item.url.includes("/api/v1/config") && item.body.includes(`"single_page_browsing":${!singleBefore}`)))
    .toBeTruthy();
  // 还原
  await singlePage.click({ force: true });
  await expect(singlePage).toBeChecked({ checked: singleBefore });

  await expect
    .poll(() => hasApiCall(apiRequests, (item) => item.method === "PUT" && item.url.includes("/api/v1/config") && item.body.includes(`"default_page_mode":"${PAGE_MODES[other]}"`)))
    .toBeTruthy();
});

test("desktop accent color picker applies and persists", async ({ page }) => {
  await page.goto("/config");
  const colors = page.getByRole("radiogroup", { name: "主题颜色" });
  const purple = colors.getByRole("radio", { name: "紫", exact: true });
  await purple.click();
  await expect(purple).toHaveAttribute("aria-checked", "true");
  await page.reload();
  await expect(colors.getByRole("radio", { name: "紫", exact: true })).toHaveAttribute("aria-checked", "true");

  // 自定义颜色：取色器选的颜色直接生效，页头和右侧都显示出来
  await colors.getByLabel("自定义颜色").evaluate((input) => {
    input.value = "#2a9d8f";
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await expect(page.locator(".set-hero__meta")).toContainText("自定义 #2A9D8F");
  await expect.poll(() => page.evaluate(() => document.documentElement.style.getPropertyValue("--brand-500"))).toBe("#2a9d8f");
  await expect(colors.getByRole("radio", { name: "紫", exact: true })).toHaveAttribute("aria-checked", "false");

  await colors.getByRole("radio", { name: "跟随系统" }).click();
  await expect(colors.getByRole("radio", { name: "跟随系统" })).toHaveAttribute("aria-checked", "true");
});

test("desktop theme cards switch the app theme", async ({ page }) => {
  await page.goto("/config");
  const themes = page.getByRole("radiogroup", { name: "界面主题" });
  const original = await themes.locator('[aria-checked="true"]').innerText();

  await themes.getByRole("radio", { name: "深色" }).click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await expect(themes.getByRole("radio", { name: "深色" })).toHaveAttribute("aria-checked", "true");
  await themes.getByRole("radio", { name: "护眼色" }).click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "sepia");

  // 换回原来的主题，不影响其它用例
  await themes.getByRole("radio", { name: original.trim() }).click();
  await expect(themes.getByRole("radio", { name: original.trim() })).toHaveAttribute("aria-checked", "true");
});
