const { test, expect } = require("../../../shared/e2e_helpers");

// 模拟 iOS App 的外壳：记下网页发来的消息，告诉网页这个版本的 App 会什么
async function pretendIosApp(page, features) {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.addInitScript((list) => {
    window.__posted = [];
    window.__ulwFeatures = list;
    window.webkit = {
      messageHandlers: {
        ultimate: { postMessage: (body) => window.__posted.push(body) },
        ultimateCall: { postMessage: () => Promise.resolve() },
      },
    };
  }, features);
}

const OLD_APP = ["modeSwitch", "native", "nativeComic", "nativeMine", "nativeTabs"];

const lastPosted = (page, type) => page.evaluate((t) => window.__posted.filter((m) => m.type === t).at(-1) || null, type);
const navPaths = async (page) => ((await lastPosted(page, "nav"))?.items || []).map((item) => item.path);

test("ios app with native home starts at home and keeps preview out of the tab bar", async ({ page }) => {
  await pretendIosApp(page, [...OLD_APP, "nativeHome"]);
  await page.goto("/");
  await expect(page).toHaveURL(/\/home$/);
  await expect.poll(() => navPaths(page)).toEqual(["/home", "/library", "/random-feed", "/subscribe", "/mine"]);
  expect((await lastPosted(page, "nav")).active).toBe("/home");
  expect((await lastPosted(page, "route")).path).toBe("/home");

  // 底部导航切页
  await page.evaluate(() => window.__ulwApp.emit("navigate", { path: "/library" }));
  await expect(page).toHaveURL(/\/library$/);
  await expect.poll(async () => (await lastPosted(page, "nav")).active).toBe("/library");

  // 网页自己跳到预览库时，底部导航停在首页
  await page.evaluate(() => window.__ulwApp.emit("native.open", { path: "/preview" }));
  await expect(page).toHaveURL(/\/preview$/);
  await expect.poll(async () => (await lastPosted(page, "nav")).active).toBe("/home");
});

test("ios native home gets watch positions saved by the web player", async ({ page }) => {
  await pretendIosApp(page, [...OLD_APP, "nativeHome"]);
  await page.goto("/");
  await expect(page).toHaveURL(/\/home$/);
  await page.evaluate(() => {
    localStorage.setItem("ultimate.player.progress:video:V1:2", "754");
    window.__ulwApp.emit("native.progress", { keys: ["V1:2", "V2:1"] });
  });
  await expect.poll(() => lastPosted(page, "native.progress")).toEqual({ type: "native.progress", positions: { "V1:2": 754 } });
});

test("pages opened from the native search stay on the web and go back to the native home", async ({ page }) => {
  await pretendIosApp(page, [...OLD_APP, "nativeHome"]);
  await page.goto("/");
  await expect(page).toHaveURL(/\/home$/);
  for (const path of ["/video/ABC-123?platform=javdb", "/comic/123%2Fabc?platform=ehentai", "/video-tag-search?platform=javdb"]) {
    await page.evaluate((target) => window.__ulwApp.emit("native.open", { path: target }), path);
    await expect.poll(() => new URL(page.url()).pathname).toBe(path.split("?")[0]);
    await expect.poll(async () => (await lastPosted(page, "route")).path).not.toBe("/home");
    await page.goBack();
    await expect.poll(async () => (await lastPosted(page, "route")).path).toBe("/home");
  }
  // 带平台的是网站上的作品，不能当成本地的用原生详情页打开
  expect(await lastPosted(page, "native.video")).toBeNull();
  expect(await lastPosted(page, "native.comic")).toBeNull();
});

test("web pages drop their own background while the ios app shows a wallpaper", async ({ page }) => {
  await pretendIosApp(page, [...OLD_APP, "nativeHome"]);
  await page.goto("/");
  await expect(page).toHaveURL(/\/home$/);
  const bodyBackground = () => page.evaluate(() => getComputedStyle(document.body).backgroundColor);
  const opaque = await bodyBackground();
  expect(opaque).not.toBe("rgba(0, 0, 0, 0)");

  await page.evaluate(() => window.__ulwApp.emit("native.wallpaper", { on: true }));
  await expect.poll(bodyBackground).toBe("rgba(0, 0, 0, 0)");
  // 换主题时不把透明的底色当成黑色报给 App
  await page.evaluate(() => { window.__posted = []; });
  await page.evaluate(() => window.__ulwApp.emit("prefs.set", { appTheme: "dark" }));
  await expect.poll(() => lastPosted(page, "theme")).not.toBeNull();
  expect((await lastPosted(page, "theme")).color).toBeNull();

  await page.evaluate(() => window.__ulwApp.emit("native.wallpaper", { on: false }));
  await expect.poll(bodyBackground).not.toBe("rgba(0, 0, 0, 0)");
});

test("older ios app keeps the previous tab bar", async ({ page }) => {
  await pretendIosApp(page, OLD_APP);
  await page.goto("/");
  await expect(page).toHaveURL(/\/library$/);
  await expect.poll(() => navPaths(page)).toEqual(["/library", "/preview", "/random-feed", "/subscribe", "/mine"]);
});

// App 换到电脑的另一个地址后，网页直接在原来那一页打开，前面没有浏览记录
test("back works on a page opened directly after switching the server address", async ({ page }) => {
  await pretendIosApp(page, [...OLD_APP, "nativeHome"]);
  await page.addInitScript(() => {
    if (sessionStorage.getItem("seeded")) return;
    sessionStorage.setItem("seeded", "1");
    sessionStorage.setItem("ulw.switch.back", "/library?switched=1");
  });
  // 放视频用的那页：原生详情页退出时，网页回到换地址之前的上一页
  await page.goto("/video/V1?native=1");
  await expect.poll(async () => (await lastPosted(page, "route"))?.native).toBe(true);
  await page.evaluate(() => window.__ulwApp.emit("native.release", {}));
  await expect(page).toHaveURL(/\/library\?switched=1/);
  expect((await lastPosted(page, "route")).native).toBe(false);
  // 已经在底部导航的页面，没有再上一层
  expect(await page.evaluate(() => window.__ulwGoUp())).toBe(false);

  // 没有记下上一页的：回首页；侧滑返回也一样
  await page.goto("/video-tag-search?platform=javdb");
  await expect.poll(async () => (await lastPosted(page, "route"))?.path).toBe("/video-tag-search");
  await page.evaluate(() => window.__ulwApp.emit("page.back", {}));
  await expect(page).toHaveURL(/\/home$/);
});
