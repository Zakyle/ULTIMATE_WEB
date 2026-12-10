const {
  test,
  expect,
  startApiRequestRecorder,
  hasApiCall,
} = require("../../../shared/e2e_helpers");

// 手机版设置页（Vant）；桌面版见 system_config_desktop_settings.spec.js
test.use({ viewport: { width: 820, height: 1000 } });

test("system config updates reader preferences including single-page mode", async ({ page }) => {
  const apiRequests = startApiRequestRecorder(page);

  await page.goto("/config?tab=comic");
  await expect(page).toHaveURL(/\/config\?tab=comic$/);

  await page.locator(".select-row", { hasText: "默认翻页模式" }).getByText("上下翻页", { exact: true }).click();
  // 阅读背景色等偏好只存在本机
  await page.locator('[data-pref="background"]').getByText("护眼", { exact: true }).click();
  await expect(page.locator('[data-pref="background"] .is-active')).toHaveText("护眼");
  await expect
    .poll(() => page.evaluate(() => JSON.parse(localStorage.getItem("ultimate.reader.prefs") || "{}").background))
    .toBe("sepia");

  const singlePageSwitch = page
    .locator(".van-cell", { hasText: "单页浏览" })
    .locator(".van-switch");
  await expect(singlePageSwitch).toBeVisible();

  const checkedBefore = (await singlePageSwitch.getAttribute("aria-checked")) === "true";
  if (!checkedBefore) {
    await singlePageSwitch.click();
  }

  await expect
    .poll(async () => (await singlePageSwitch.getAttribute("aria-checked")) === "true")
    .toBeTruthy();

  expect(
    hasApiCall(
      apiRequests,
      (item) =>
        item.method === "PUT" &&
        item.url.includes("/api/v1/config") &&
        item.body.includes('"default_page_mode":"up_down"'),
    ),
  ).toBeTruthy();

  expect(
    hasApiCall(
      apiRequests,
      (item) =>
        item.method === "PUT" &&
        item.url.includes("/api/v1/config") &&
        item.body.includes('"single_page_browsing":true'),
    ),
  ).toBeTruthy();
});
