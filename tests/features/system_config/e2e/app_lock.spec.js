const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护锁屏码（桌面端、浏览器由网页自己锁）。
 * - 测试步骤:
 *   1. 设置锁屏码：两次不一样要重来；设好后刷新不用再输。
 *   2. 新打开的页面要先输锁屏码，没解锁前主界面不加载；错 5 次要等。
 *   3. 太久没操作、缩到托盘会锁上，快捷键不会漏给后面的页面。
 *   4. 忘了可以用项目密码去掉；核对过现在的锁屏码才能更改和关闭。
 *   5. 手机版设置页、安卓 App 的设置项。
 *   6. 锁上时收起桌面小窗；设了锁屏码后系统的播放卡片不写片名；项目密码输错太多次要等。
 * - 历史变更:
 *   - 2026-12-28: 新增锁屏码。
 *   - 2026-12-29: 锁上时收起小窗；隐藏正在播放的片名；项目密码输错太多次要等。
 */
const SHOTS = process.env.E2E_SHOT_DIR;
const shot = async (page, name) => { if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png` }); };

const lockOf = (page) => page.locator(".app-lock");
const card = (page, title) => page.locator(".f-setting", { has: page.locator(".f-setting__title", { hasText: new RegExp(`^${title}$`) }) });

async function type(page, pin) {
  for (const digit of pin) await page.keyboard.press(digit);
}

async function setup(page, pin = "2580") {
  await page.goto("/config");
  await card(page, "锁屏码").getByRole("switch").click({ force: true });
  await expect(lockOf(page)).toContainText("设置锁屏码");
  await type(page, pin);
  await expect(lockOf(page)).toContainText("再输一次");
  await type(page, pin);
  await expect(lockOf(page)).toHaveCount(0);
  await expect(card(page, "锁屏码").getByRole("switch")).toBeChecked();
}

test("lock code is set, survives refresh and guards a new window", async ({ page, context }) => {
  await page.goto("/config");
  const toggle = card(page, "锁屏码").getByRole("switch");
  await expect(card(page, "自动锁定")).toHaveCount(0);

  // 取消：开关弹回去
  await toggle.click({ force: true });
  await shot(page, "lock-set");
  await page.keyboard.press("Escape");
  await expect(lockOf(page)).toHaveCount(0);
  await expect(toggle).not.toBeChecked();

  // 两次不一样要重来；改用 6 位
  await toggle.click({ force: true });
  await lockOf(page).getByRole("button", { name: "改用 6 位数字" }).click();
  await type(page, "123456");
  await expect(lockOf(page)).toContainText("再输一次");
  await type(page, "123457");
  await expect(lockOf(page)).toContainText("两次输的不一样");
  await type(page, "123456");
  await expect(lockOf(page)).toContainText("再输一次");
  await type(page, "123456");
  await expect(lockOf(page)).toHaveCount(0);
  await expect(toggle).toBeChecked();
  await shot(page, "lock-settings");
  // 不存明文
  expect(await page.evaluate(() => localStorage.getItem("ulw.lock"))).not.toContain("123456");

  // 刷新不用再输
  await page.reload();
  await expect(card(page, "自动锁定")).toBeVisible();
  await expect(lockOf(page)).toHaveCount(0);

  // 新打开的：先锁着，主界面还没加载
  const fresh = await context.newPage();
  await fresh.goto("/config");
  await expect(lockOf(fresh)).toContainText("输入锁屏码");
  await shot(fresh, "lock-screen");
  expect(await fresh.locator("#app > *").count()).toBe(0);
  // 锁着时刷新还是锁着
  await fresh.reload();
  await expect(lockOf(fresh)).toBeVisible();
  // 按屏幕上的键也行，删一位再输
  for (const digit of ["1", "2", "3", "9"]) await lockOf(fresh).getByRole("button", { name: digit, exact: true }).click();
  await lockOf(fresh).getByRole("button", { name: "删除一位" }).click();
  for (const digit of ["4", "5", "6"]) await lockOf(fresh).getByRole("button", { name: digit, exact: true }).click();
  await expect(lockOf(fresh)).toHaveCount(0);
  await expect(card(fresh, "自动锁定")).toBeVisible();
});

test("wrong codes are throttled and the right one works after waiting", async ({ page }) => {
  await page.clock.install();
  await setup(page);
  await page.getByRole("button", { name: "立即锁定" }).first().click();
  await expect(lockOf(page)).toContainText("输入锁屏码");
  for (let i = 0; i < 5; i += 1) {
    await type(page, "0000");
    await page.clock.runFor(100);
    await expect(lockOf(page)).toContainText(i < 4 ? "锁屏码不对" : /错太多次了，\d+ 秒后再试/);
  }
  await expect(lockOf(page).getByRole("button", { name: "1", exact: true })).toBeDisabled();
  await shot(page, "lock-wait");
  // 等待时间没到，对的也不收；刷新绕不过去
  await type(page, "2580");
  await expect(lockOf(page)).toBeVisible();
  await page.reload();
  await expect(lockOf(page)).toContainText("秒后再试");
  await page.clock.fastForward(31_000);
  await page.clock.runFor(600);
  await expect(lockOf(page).getByRole("button", { name: "1", exact: true })).toBeEnabled();
  await type(page, "2580");
  await page.clock.runFor(1000);
  await expect(lockOf(page)).toHaveCount(0);
});

test("locks when idle or sent to the tray and keeps shortcuts away from the page", async ({ page }) => {
  await page.clock.install();
  await setup(page);
  await page.getByRole("button", { name: "自动锁定" }).click();
  await page.getByRole("menuitem", { name: "1 分钟没操作" }).click();
  await page.clock.runFor(40_000);
  await page.mouse.move(300, 300);
  await page.clock.runFor(40_000);
  await expect(lockOf(page)).toHaveCount(0);
  await page.clock.runFor(35_000);
  await expect(lockOf(page)).toContainText("输入锁屏码");
  await expect(page).toHaveTitle("Ultimate");

  // 后面的页面看不见，Ctrl+K 也到不了搜索框
  await expect(page.locator("#app")).toBeHidden();
  await page.keyboard.press("Control+k");
  expect(await page.evaluate(() => document.activeElement?.type || "")).not.toBe("search");
  await type(page, "2580");
  await page.clock.runFor(1000);
  await expect(lockOf(page)).toHaveCount(0);
  await expect(page.locator("#app")).toBeVisible();
  await expect(page).not.toHaveTitle("Ultimate");

  // 桌面端：最小化不锁（没选「一离开就锁」），缩到托盘会锁
  await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-desktop-away", { detail: "minimize" })));
  await expect(lockOf(page)).toHaveCount(0);
  await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-desktop-away", { detail: "tray" })));
  await expect(lockOf(page)).toBeVisible();
});

test("a playing video keeps the page unlocked", async ({ page }) => {
  await page.clock.install();
  await setup(page);
  await page.evaluate(() => {
    const video = document.createElement("video");
    Object.defineProperty(video, "paused", { get: () => window.__stopped === true });
    document.querySelector("#app").appendChild(video);
  });
  await page.clock.runFor(20 * 60_000);
  await expect(lockOf(page)).toHaveCount(0);
  // 关掉「放视频时不锁」：到时间照样锁
  await card(page, "放视频时不锁").getByRole("switch").click({ force: true });
  await expect(card(page, "放视频时不锁").getByRole("switch")).not.toBeChecked();
  await page.clock.runFor(6 * 60_000);
  await expect(lockOf(page)).toBeVisible();
  await type(page, "2580");
  await page.clock.runFor(1000);
  await expect(lockOf(page)).toHaveCount(0);
});

test("tray lock can be turned off in the desktop window and survives a code change", async ({ page }) => {
  await page.addInitScript(() => {
    const api = new Proxy({}, { get: (_, name) => (name === "then" ? undefined : async () => (name === "capabilities" ? { custom_titlebar: true } : null)) });
    window.pywebview = { api };
  });
  await setup(page);
  const tray = card(page, "缩到托盘时锁定").getByRole("switch");
  await expect(tray).toBeChecked();
  await tray.click({ force: true });
  await expect(tray).not.toBeChecked();
  // 改锁屏码后选项还在
  await page.getByRole("button", { name: "更改", exact: true }).click();
  await shot(page, "lock-desktop-bar");
  await expect(lockOf(page).getByRole("button", { name: "最小化" })).toBeVisible();
  for (const pin of ["2580", "1470", "1470"]) {
    await type(page, pin);
    await page.waitForTimeout(250);
  }
  await expect(lockOf(page)).toHaveCount(0);
  await page.reload();
  await expect(tray).not.toBeChecked();
  await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-desktop-away", { detail: "tray" })));
  await expect(lockOf(page)).toHaveCount(0);
  await tray.click({ force: true });
  await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-desktop-away", { detail: "tray" })));
  await expect(lockOf(page)).toBeVisible();
});

test("the lock is opaque over wallpapers and window materials in every theme", async ({ page }) => {
  await setup(page);
  const themes = [["light", "rgb(243, 243, 243)"], ["dark", "rgb(32, 32, 32)"], ["sepia", "rgb(235, 227, 210)"]];
  const look = (theme) => page.evaluate((value) => {
    const root = document.documentElement;
    root.dataset.theme = value;
    root.classList.add("has-backdrop", "has-wallpaper");
    root.style.setProperty("--f-wallpaper", "linear-gradient(135deg, #ff00c8, #00ffd5)");
  }, theme);
  const check = async (name) => {
    for (const [theme, color] of themes) {
      await look(theme);
      // 底色真的透明了，不然这条测不出问题
      expect(await page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--f-mica").trim())).toBe("transparent");
      await expect(lockOf(page)).toHaveCSS("background-color", color);
      await expect(lockOf(page)).toHaveCSS("opacity", "1");
      await shot(page, `lock-solid-${name}-${theme}`);
    }
  };
  await page.getByRole("button", { name: "更改", exact: true }).click();
  await expect(lockOf(page)).toBeVisible();
  await check("prompt");
  await page.keyboard.press("Escape");
  await expect(lockOf(page)).toHaveCount(0);
  await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-desktop-away", { detail: "tray" })));
  await expect(lockOf(page)).toBeVisible();
  await check("locked");
});

test("the desktop mini player window is never locked", async ({ page }) => {
  await setup(page);
  const mini = await page.context().newPage();
  await mini.goto("/mini-player");
  await expect(mini.locator(".mini-player")).toBeVisible();
  await expect(lockOf(mini)).toHaveCount(0);
});

test("locking puts the mini player away and unlocking brings it back", async ({ page }) => {
  await page.addInitScript(() => {
    window.__calls = [];
    const api = new Proxy({}, { get: (_, name) => (name === "then" ? undefined : async (...args) => {
      if (String(name).includes("lock_mini")) window.__calls.push([name, ...args]);
      return name === "capabilities" ? { custom_titlebar: true } : null;
    }) });
    window.pywebview = { api };
  });
  await setup(page);
  await page.evaluate(() => { window.__calls = []; });
  // 自动锁的不打断正在放的，点「立即锁定」的不管在不在放都收起来
  await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-desktop-away", { detail: "tray" })));
  await expect(lockOf(page)).toBeVisible();
  await type(page, "2580");
  await expect(lockOf(page)).toHaveCount(0);
  await page.getByRole("button", { name: "立即锁定" }).first().click();
  await expect(lockOf(page)).toBeVisible();
  await type(page, "2580");
  await expect(lockOf(page)).toHaveCount(0);
  expect(await page.evaluate(() => window.__calls)).toEqual([
    ["lock_mini_player", false], ["unlock_mini_player"], ["lock_mini_player", true], ["unlock_mini_player"],
  ]);
});

test("the system media card hides what is playing once a lock code is set", async ({ page }) => {
  const mini = await page.context().newPage();
  const shown = () => mini.evaluate(() => {
    const data = navigator.mediaSession.metadata;
    return [data?.title, data?.artist, data?.artwork?.length, document.title];
  });
  const address = "/mini-player?src=%2Fnone.mp4&title=%E7%A7%98%E5%AF%86%E7%89%87%E5%90%8D";
  await mini.goto(address);
  await expect.poll(shown).toEqual(["秘密片名", "", 0, "秘密片名"]);

  await page.goto("/config");
  await expect(card(page, "隐藏正在播放的片名")).toHaveCount(0);
  await setup(page);
  // 已经开着的小窗马上跟着变
  await expect.poll(async () => (await shown())[0]).toBe("Ultimate");
  await mini.reload();
  await expect.poll(shown).toEqual(["Ultimate", "", 0, "Ultimate"]);

  const toggle = card(page, "隐藏正在播放的片名").getByRole("switch");
  await expect(toggle).toBeChecked();
  await toggle.scrollIntoViewIfNeeded();
  await shot(page, "lock-hide-media");
  await toggle.click({ force: true });
  await expect.poll(async () => (await shown())[0]).toBe("秘密片名");
});

test("too many wrong project passwords say how long to wait", async ({ page }) => {
  const reply = { status: 429, json: { code: 429, msg: "密码输错太多次，请 30 秒后再试", data: { wait_seconds: 30 } } };
  await setup(page);
  await page.route("**/api/v1/auth/status", (route) => route.fulfill({ json: { code: 200, data: { enabled: true, authenticated: true, mode: "normal" } } }));
  await page.route("**/api/v1/auth/verify", (route) => route.fulfill(reply));
  await page.route("**/api/v1/auth/login", (route) => route.fulfill(reply));
  await page.getByRole("button", { name: "立即锁定" }).first().click();
  await lockOf(page).getByRole("button", { name: "忘记锁屏码" }).click();
  await lockOf(page).getByLabel("项目密码").pressSequentially("nope");
  await page.keyboard.press("Enter");
  await expect(lockOf(page)).toContainText("请 30 秒后再试");

  const login = await page.context().newPage();
  await login.addInitScript(() => localStorage.removeItem("ulw.lock"));
  await login.route("**/api/v1/auth/status", (route) => route.fulfill({ json: { code: 200, data: { enabled: true, authenticated: false, mode: "private" } } }));
  await login.route("**/api/v1/auth/login", (route) => route.fulfill(reply));
  await login.goto("/login");
  await login.locator("input[type=password]").fill("nope");
  await login.keyboard.press("Enter");
  await expect(login.getByText("请 30 秒后再试")).toBeVisible();
  await shot(login, "login-throttled");
});

// 网页自己的锁不能管到 App：App 里由原生锁，网页这边再锁一次会输两遍、还会挡住原生界面要用的网页
for (const app of ["ios", "android", "old android"]) {
  test(`the web lock stays out of the ${app} app`, async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.addInitScript((kind) => {
      if (kind === "ios") {
        window.__ulwFeatures = ["modeSwitch", "native", "nativeComic", "nativeMine", "nativeTabs", "nativeHome"];
        window.webkit = { messageHandlers: { ultimate: { postMessage() {} }, ultimateCall: { postMessage: () => Promise.resolve() } } };
      } else {
        window.UltimateAndroid = { info: () => "{}", features: () => "", setTheme() {}, keyboardOverlay() {} };
        if (kind === "android") window.UltimateAndroid.lock = () => JSON.stringify({ enabled: true, timeout: 0 });
      }
      localStorage.setItem("ulw.lock", JSON.stringify({ salt: "x", hash: "y", length: 4, timeout: 1 }));
      window.__keys = [];
      window.addEventListener("keydown", (event) => window.__keys.push(event.key));
    }, app);
    await page.clock.install();
    await page.goto("/config?web=1");
    await expect(page.locator("#app > *").first()).toBeVisible();
    await page.clock.runFor(5 * 60_000);
    await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-desktop-away", { detail: "tray" })));
    await expect(page.locator(".app-lock-root")).toHaveCount(0);
    expect(await page.evaluate(() => document.documentElement.classList.contains("ulw-locked"))).toBe(false);
    await page.keyboard.press("5");
    expect(await page.evaluate(() => window.__keys)).toEqual(["5"]);
    // 设置项只在会锁的 App 里出现；iOS 的在 App 自己的设置页
    await expect(page.getByRole("switch", { name: "锁屏码" })).toHaveCount(app === "android" ? 1 : 0);
  });
}

test("changing and turning off need the current code, a forgotten one is reset by password", async ({ page }) => {
  await setup(page);
  await page.getByRole("button", { name: "更改", exact: true }).click();
  await expect(lockOf(page)).toContainText("输入现在的锁屏码");
  await type(page, "1111");
  await expect(lockOf(page)).toContainText("锁屏码不对");
  await type(page, "2580");
  await expect(lockOf(page)).toContainText("设置锁屏码");
  await type(page, "1470");
  await expect(lockOf(page)).toContainText("再输一次");
  await type(page, "1470");
  await expect(lockOf(page)).toHaveCount(0);

  // 忘了：用项目密码
  await page.route("**/api/v1/auth/status", (route) => route.fulfill({ json: { code: 200, data: { enabled: true, authenticated: true, mode: "normal" } } }));
  await page.route("**/api/v1/auth/verify", (route) => route.fulfill({
    json: { code: 200, data: { valid: route.request().postDataJSON().password === "right" } }
  }));
  await page.getByRole("button", { name: "立即锁定" }).first().click();
  await lockOf(page).getByRole("button", { name: "忘记锁屏码" }).click();
  const field = lockOf(page).getByLabel("项目密码");
  await field.pressSequentially("wrong1");
  await shot(page, "lock-forgot");
  await field.press("Enter");
  await expect(lockOf(page)).toContainText("项目密码不对");
  await field.pressSequentially("right");
  await field.press("Enter");
  await expect(lockOf(page)).toHaveCount(0);
  await expect(card(page, "锁屏码").getByRole("switch")).not.toBeChecked();

  // 关闭也要先输
  await setup(page, "3690");
  await card(page, "锁屏码").getByRole("switch").click({ force: true });
  await expect(card(page, "锁屏码").getByRole("switch")).toBeChecked();
  await type(page, "3690");
  await expect(lockOf(page)).toHaveCount(0);
  await expect(card(page, "锁屏码").getByRole("switch")).not.toBeChecked();
  expect(await page.evaluate(() => localStorage.getItem("ulw.lock"))).toBeNull();
});

test("password check endpoint leaves the login state alone", async ({ request }) => {
  const base = `http://127.0.0.1:${process.env.E2E_BACKEND_PORT || 5010}`;
  const before = await (await request.get(`${base}/api/v1/auth/status`)).json();
  const res = await (await request.post(`${base}/api/v1/auth/verify`, { data: { password: "definitely-wrong" } })).json();
  expect(res.data.valid).toBe(false);
  const after = await (await request.get(`${base}/api/v1/auth/status`)).json();
  expect(after.data).toEqual(before.data);
});

test.describe("phone", () => {
  test.use({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });

  test("mobile settings turn the lock on and pick a timeout", async ({ page, context }) => {
    await page.goto("/config");
    await page.getByRole("switch", { name: "锁屏码" }).click();
    for (const digit of "25802580") {
      await lockOf(page).getByRole("button", { name: digit, exact: true }).click();
      if (digit === "0") await page.waitForTimeout(150);
    }
    await expect(lockOf(page)).toHaveCount(0);
    await page.locator(".select-row", { hasText: "自动锁定" }).click();
    await page.locator(".select-option", { hasText: "15 分钟没操作" }).click();
    await expect(page.locator(".select-row", { hasText: "自动锁定" })).toContainText("15 分钟没操作");
    await page.getByText("更改锁屏码").scrollIntoViewIfNeeded();
    await shot(page, "lock-mobile-settings");
    const fresh = await context.newPage();
    await fresh.goto("/library");
    await expect(lockOf(fresh)).toBeVisible();
    await shot(fresh, "lock-mobile");
    await fresh.setViewportSize({ width: 844, height: 390 });
    await expect(lockOf(fresh).getByRole("button", { name: "0", exact: true })).toBeInViewport({ ratio: 1 });
    await expect(lockOf(fresh).getByRole("button", { name: "忘记锁屏码" })).toBeInViewport({ ratio: 1 });
    await shot(fresh, "lock-mobile-landscape");
  });

  test("android app shows the native lock settings", async ({ page }) => {
    await page.addInitScript(() => {
      const state = { enabled: true, timeout: 1, biometric: true, biometricName: "指纹", hideMedia: true };
      window.__lockCalls = [];
      window.UltimateAndroid = {
        info: () => "{}", features: () => "", setTheme() {}, keyboardOverlay() {},
        lock(json) {
          const data = JSON.parse(json);
          window.__lockCalls.push(data);
          if ("value" in data) state[data.type] = data.value;
          return JSON.stringify(state);
        }
      };
      // 网页自己存的不该起作用
      localStorage.setItem("ulw.lock", JSON.stringify({ salt: "x", hash: "y", length: 4, timeout: 0 }));
    });
    await page.goto("/config");
    await expect(page.getByRole("switch", { name: "指纹解锁" })).toBeChecked();
    await expect(lockOf(page)).toHaveCount(0);
    await page.getByRole("switch", { name: "指纹解锁" }).click();
    await expect(page.getByRole("switch", { name: "指纹解锁" })).not.toBeChecked();
    await page.getByRole("switch", { name: "最近任务里隐藏画面" }).click();
    await expect(page.getByRole("switch", { name: "最近任务里隐藏画面" })).not.toBeChecked();
    await page.getByRole("switch", { name: "隐藏正在播放的片名" }).click();
    await expect(page.getByRole("switch", { name: "隐藏正在播放的片名" })).not.toBeChecked();
    await expect(page.getByText("放视频时不锁")).toHaveCount(0);
    await page.locator(".select-row", { hasText: "自动锁定" }).click();
    await page.locator(".select-option", { hasText: "一离开就锁" }).click();
    await expect(page.locator(".select-row", { hasText: "自动锁定" })).toContainText("一离开就锁");
    await page.getByText("更改锁屏码").click();
    await page.getByRole("switch", { name: "锁屏码", exact: true }).click();
    const calls = await page.evaluate(() => window.__lockCalls.map((item) => item.type));
    expect(calls).toEqual(["state", "biometric", "hideRecents", "hideMedia", "timeout", "change", "disable"]);
    // 外壳关掉后通知网页
    await page.evaluate(() => window.dispatchEvent(new CustomEvent("ulw-lock-state", { detail: { enabled: false, timeout: 0 } })));
    await expect(page.getByText("更改锁屏码")).toHaveCount(0);
  });
});
