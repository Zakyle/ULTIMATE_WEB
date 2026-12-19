const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面布局的左侧导航（展开 / 窄栏）、右侧滚动条和安卓平板的壁纸入口。
 * - 测试步骤:
 *   1. 展开和收成窄栏后，选中项都有底色和左侧指示条；窄栏里漫画 / 视频按钮不互相压住，收藏和历史还在。
 *   2. 右侧滚动条不占宽度，拖到底页面就到底，点中间跳到中间；内容不够一屏时不出现。
 *   3. 安卓平板上能选壁纸，状态栏颜色跟着壁纸，移除后恢复。
 *   4. 窄屏的侧栏是抽屉：窄栏一直在，展开的侧栏整个滑出、整个滑走；触屏可以跟手拉出和推回。
 *   5. 从「本地文件已失效」里点清理，确认框盖在它上面；禁用的按钮看得见字；Esc 只关确认框。
 * - 历史变更:
 *   - 2026-12-19: 新增。
 */
test.use({ viewport: { width: 1280, height: 800 } });

test("navigation looks the same expanded and collapsed", async ({ page }) => {
  await page.goto("/library");
  const nav = page.getByRole("navigation", { name: "主导航" });
  const active = nav.getByRole("link", { name: /本地库/ });
  const look = () => active.evaluate((el) => {
    const bar = getComputedStyle(el, "::before");
    return [getComputedStyle(el).backgroundColor, getComputedStyle(el).borderRadius, bar.backgroundColor, bar.width];
  });
  await expect(active).toHaveAttribute("aria-current", "page");
  const expanded = await look();

  await page.getByRole("button", { name: "收起导航" }).click();
  await expect(nav).toHaveClass(/is-rail/);
  expect(await look()).toEqual(expanded);
  const comic = await nav.getByRole("button", { name: /漫画/ }).boundingBox();
  const video = await nav.getByRole("button", { name: /视频/ }).boundingBox();
  expect(comic.height).toBeGreaterThanOrEqual(40);
  expect(video.y).toBeGreaterThanOrEqual(comic.y + comic.height);
  await expect(nav.getByRole("button", { name: "收藏" })).toBeVisible();
  await nav.getByRole("link", { name: /历史/ }).click();
  await expect(page).toHaveURL(/\/history$/);
  await expect(nav.getByRole("link", { name: /历史/ })).toHaveAttribute("aria-current", "page");
});

test("page scrollbar floats over the content and can be dragged", async ({ page }) => {
  await page.goto("/config");
  const bar = page.locator(".f-page-bar");
  await expect(bar).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.clientWidth)).toBe(1280);

  const maxScroll = await page.evaluate(() => document.documentElement.scrollHeight - innerHeight);
  const scrollY = () => page.evaluate(() => Math.round(scrollY));
  const thumb = page.locator(".f-page-bar__thumb");
  const box = await thumb.boundingBox();
  await page.mouse.move(box.x + box.width / 2, box.y + 20);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width / 2, 900, { steps: 5 });
  await page.mouse.up();
  await expect.poll(scrollY).toBeGreaterThanOrEqual(maxScroll - 2);
  await expect.poll(async () => { const b = await thumb.boundingBox(); return Math.round(b.y + b.height); }).toBe(800);

  // 滑块在最底下，点轨道最上面回到顶部
  await page.mouse.click(box.x + box.width / 2, 50);
  await expect.poll(scrollY).toBe(0);

  await page.setViewportSize({ width: 1280, height: 4000 });
  await expect(bar).toBeHidden();
});

test.describe("android tablet", () => {
  test.use({ viewport: { width: 1280, height: 800 }, screen: { width: 1280, height: 800 }, hasTouch: true });

  test("wallpaper works on the tablet and tints the status bar", async ({ page }) => {
    await page.addInitScript(() => {
      window.barColors = [];
      window.UltimateAndroid = { setTheme: (_mode, color) => window.barColors.push(color), info: () => "{}" };
    });
    await page.goto("/config");
    await expect(page.locator("html")).toHaveClass(/ui-touch/);
    const red = await page.evaluate(() => {
      const canvas = document.createElement("canvas");
      canvas.width = 64;
      canvas.height = 40;
      const ctx = canvas.getContext("2d");
      ctx.fillStyle = "#ff0000";
      ctx.fillRect(0, 0, 64, 40);
      return canvas.toDataURL("image/png").split(",")[1];
    });
    await page.getByLabel("选择壁纸图片").setInputFiles({ name: "red.png", mimeType: "image/png", buffer: Buffer.from(red, "base64") });
    await expect(page.locator("html")).toHaveClass(/has-wallpaper/);

    const redness = () => page.evaluate(() => {
      const color = window.barColors[window.barColors.length - 1] || "";
      return parseInt(color.slice(1, 3), 16) - parseInt(color.slice(3, 5), 16);
    });
    await page.evaluate(() => window.scrollTo(0, 0));
    await expect.poll(redness).toBeGreaterThan(40);

    await page.getByRole("button", { name: "移除壁纸" }).click();
    await page.evaluate(() => window.scrollTo(0, 0));
    await expect.poll(redness).toBeLessThan(10);
  });
});

// 用触屏指针事件拖，返回每一步之后侧栏的位置
async function touchDrag(page, from, to, { release = true } = {}) {
  return page.evaluate(async ([a, b, up]) => {
    const start = document.elementFromPoint(a.x, a.y);
    const fire = (type, x, y) => start.dispatchEvent(new PointerEvent(type, {
      pointerId: 7, pointerType: "touch", isPrimary: true, bubbles: true, clientX: x, clientY: y,
    }));
    const frame = () => new Promise((resolve) => requestAnimationFrame(resolve));
    const edges = [];
    fire("pointerdown", a.x, a.y);
    for (let i = 1; i <= 8; i += 1) {
      fire("pointermove", a.x + ((b.x - a.x) * i) / 8, a.y + ((b.y - a.y) * i) / 8);
      await frame();
      await frame();
      edges.push(Math.round(document.querySelector(".f-pane.is-drawer").getBoundingClientRect().right));
    }
    if (up) fire("pointerup", b.x, b.y);
    return edges;
  }, [from, to, release]);
}

test("narrow drawer slides fully in and out over a fixed rail", async ({ page }) => {
  await page.setViewportSize({ width: 1060, height: 800 });
  await page.goto("/library");
  const rail = page.locator(".f-pane.is-rail");
  const drawer = page.locator(".f-pane.is-drawer");
  const scrim = page.locator(".f-pane-scrim");
  await expect(rail).toBeVisible();
  await expect(drawer).toBeHidden();

  await page.getByRole("button", { name: "展开导航" }).click();
  await expect(drawer).toBeVisible();
  await expect.poll(async () => (await drawer.boundingBox()).x).toBe(0);
  await expect(rail).toBeVisible();

  // 收回：一路向左，滑到完全看不见才隐藏，窄栏一直没动
  await page.evaluate(() => {
    window.drawerEdges = [];
    const pane = document.querySelector(".f-pane.is-drawer");
    const tick = () => {
      if (pane.classList.contains("is-hidden")) return;
      window.drawerEdges.push(pane.getBoundingClientRect().right);
      requestAnimationFrame(tick);
    };
    tick();
  });
  await scrim.click({ position: { x: 800, y: 300 } });
  await expect(drawer).toBeHidden();
  await expect(scrim).toBeHidden();
  const edges = await page.evaluate(() => window.drawerEdges);
  expect(edges).toEqual([...edges].sort((a, b) => b - a));
  expect(edges[edges.length - 1]).toBeLessThan(20);
  expect((await rail.boundingBox()).x).toBe(0);

  // 触屏：从窄栏往右拉，跟着手指走；没过一半松手就收回去
  const pulled = await touchDrag(page, { x: 40, y: 500 }, { x: 280, y: 500 });
  expect(pulled).toEqual([...pulled].sort((a, b) => a - b));
  expect(pulled[3]).toBeLessThan(200);
  await expect.poll(async () => (await drawer.boundingBox()).x).toBe(0);
  await expect(drawer).toBeVisible();
  await touchDrag(page, { x: 700, y: 500 }, { x: 450, y: 500 });
  await expect(drawer).toBeHidden();
});

test("cleanup confirm sits above the missing files dialog", async ({ page }) => {
  let items = [{ id: "CX1", title: "丢失的漫画", status: "missing", reason: "文件夹不存在", location: "X:/gone" }];
  await page.route("**/api/v1/local-library/missing**", (route) => route.fulfill({ json: { code: 200, msg: "", data: { items, total: items.length, count: items.length } } }));
  // 强调色、窗口材质都在时按钮上的字最容易看不见
  await page.addInitScript(() => {
    window.pywebview = { api: { capabilities: async () => ({ backdrop: true, backdrop_kind: "acrylic" }) } };
  });
  await page.goto("/library");
  await page.getByRole("button", { name: "查看并清理" }).click();
  const box = page.getByRole("dialog").filter({ hasText: "本地文件已失效" });
  await expect(box.getByText("丢失的漫画")).toBeVisible();

  await box.getByRole("button", { name: "一键清空" }).click();
  const ask = page.getByRole("dialog", { name: "清理失效内容" });
  await expect(ask).toBeVisible();
  // 真的在最上面：按钮中心点到的就是它自己
  const onTop = await ask.locator('[data-role="primary"]').evaluate((el) => {
    const rect = el.getBoundingClientRect();
    return el.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
  });
  expect(onTop).toBe(true);
  // 浏览器里没有安卓返回键，用 Esc；后面的框留着
  await page.keyboard.press("Escape");
  await expect(ask).toBeHidden();
  await expect(box).toBeVisible();

  items = [];
  await box.getByRole("button", { name: /重新检查/ }).click();
  await expect(box.getByText(/没有失效的/)).toBeVisible();
  const disabled = box.getByRole("button", { name: "一键清空" });
  await expect(disabled).toBeDisabled();
  expect(await disabled.evaluate((el) => getComputedStyle(el).color)).toBe("rgb(255, 255, 255)");
});
