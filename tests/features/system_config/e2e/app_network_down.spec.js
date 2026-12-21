const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护「接口连不上电脑时告诉 App」：iOS、安卓外壳据此换到备用地址。
 * - 测试步骤:
 *   1. 装作在 iOS App / 安卓外壳里，让接口请求连不上（abort）。
 *   2. iOS 收到 net.down 消息，安卓调用 netDown()。
 *   3. 电脑返回了错误（500）不算连不上，不通知。
 * - 历史变更:
 *   - 2026-12-21: 新增主地址、备用地址自动切换。
 */

test("ios app is told when the computer cannot be reached, not when it answers with an error", async ({ page }) => {
  await page.addInitScript(() => {
    window.__posted = [];
    window.__ulwFeatures = ["modeSwitch", "native", "nativeComic", "nativeMine", "nativeTabs"];
    window.webkit = {
      messageHandlers: {
        ultimate: { postMessage: (body) => window.__posted.push(body) },
        ultimateCall: { postMessage: () => Promise.resolve() },
      },
    };
  });
  const downCount = () => page.evaluate(() => window.__posted.filter((m) => m.type === "net.down").length);

  await page.route("**/api/v1/**", (route) =>
    route.fulfill({ status: 500, contentType: "application/json", body: JSON.stringify({ code: 500, msg: "boom" }) }),
  );
  await page.goto("/config");
  await page.waitForLoadState("networkidle");
  expect(await downCount()).toBe(0);

  await page.unroute("**/api/v1/**");
  await page.route("**/api/v1/**", (route) => route.abort("connectionrefused"));
  await page.reload();
  await expect.poll(downCount).toBeGreaterThan(0);
});

test("android shell is told when the computer cannot be reached", async ({ page }) => {
  await page.addInitScript(() => {
    window.__down = 0;
    window.UltimateAndroid = { setTheme: () => {}, info: () => "{}", netDown: () => { window.__down += 1; } };
  });
  await page.route("**/api/v1/**", (route) => route.abort("connectionrefused"));
  await page.goto("/config");
  await expect.poll(() => page.evaluate(() => window.__down)).toBeGreaterThan(0);
});

test("older android shell without netDown keeps working", async ({ page }) => {
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  await page.addInitScript(() => {
    window.UltimateAndroid = { setTheme: () => {}, info: () => "{}" };
  });
  await page.route("**/api/v1/**", (route) => route.abort("connectionrefused"));
  await page.goto("/config");
  await page.waitForLoadState("networkidle");
  expect(errors.filter((message) => /netDown/.test(message))).toEqual([]);
});
