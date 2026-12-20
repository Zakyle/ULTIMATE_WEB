const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护电脑端双页并排阅读（左右翻页 + 单页浏览 + 宽窗口）。
 * - 测试数据: CA100003 共 5 页；页面尺寸接口固定返回第 4 页横图、其余竖图
 *   （种子图片的尺寸随运行目录变化，不能直接依赖）。
 * - 测试步骤:
 *   1. 封面单独：分组为 1 / 2-3 / 4 / 5，打开第 2 页落在「2-3」，方向键按组翻页。
 *   2. 从右往左读：同一格里两页对调（3 在左、2 在右）。
 *   3. 关掉「封面单独」：第 1、2 页成对。
 *   4. 窗口变窄（竖屏）时自动退回一屏一页。
 * - 历史变更:
 *   - 2026-12-10: 新增双页并排。
 */
test.use({ viewport: { width: 1280, height: 800 } });

const COMIC_ID = "CA100003";

async function openReader(page, { reversed = false, cover = true, pageNo = 1 } = {}) {
  await page.addInitScript(({ reversed, cover }) => {
    const config = JSON.parse(localStorage.getItem("comic_config") || "{}");
    Object.assign(config, { defaultPageMode: "left_right", singlePageBrowsing: true, leftRightReadingReversed: reversed });
    localStorage.setItem("comic_config", JSON.stringify(config));
    const prefs = JSON.parse(localStorage.getItem("ultimate.reader.prefs") || "{}");
    Object.assign(prefs, { doublePage: true, doublePageCover: cover });
    localStorage.setItem("ultimate.reader.prefs", JSON.stringify(prefs));
  }, { reversed, cover });
  await page.route("**/api/v1/comic/page_dims**", (route) =>
    route.fulfill({
      json: { code: 200, msg: "ok", data: { dims: [[200, 300], [200, 300], [200, 300], [400, 300], [200, 300]] } },
    })
  );
  await page.goto(`/reader/${COMIC_ID}?page=${pageNo}`);
  await expect(page.locator(".left-right-mode .page").first()).toBeVisible();
}

/** 每格里的页码，按屏幕从左到右 */
function slots(page) {
  return page.locator(".left-right-mode .page").evaluateAll((nodes) =>
    nodes.map((node) => [...node.querySelectorAll("img")].map((img) => img.dataset.page).join(","))
  );
}

/** 当前停在视口里的那一格 */
function visibleSlot(page) {
  return page.locator(".left-right-mode").evaluate((container) => {
    const left = container.getBoundingClientRect().left;
    const slot = [...container.querySelectorAll(".page")].find(
      (node) => Math.abs(node.getBoundingClientRect().left - left) < 4
    );
    return slot ? [...slot.querySelectorAll("img")].map((img) => img.dataset.page).join(",") : "";
  });
}

async function pageLabel(page) {
  if (!(await page.locator(".rdc-bottom").isVisible().catch(() => false))) await page.keyboard.press("m");
  return (await page.locator(".rdc-bottom .rdc-page").first().textContent()) || "";
}

test("double page pairs pages, keeps wide page alone and steps by spread", async ({ page }) => {
  await openReader(page, { pageNo: 2 });
  await expect.poll(() => slots(page)).toEqual(["1", "2,3", "4", "5"]);
  await expect.poll(() => visibleSlot(page)).toBe("2,3");
  await expect.poll(() => pageLabel(page)).toBe("2-3");

  await page.keyboard.press("ArrowRight");
  await expect.poll(() => visibleSlot(page)).toBe("4");
  await page.keyboard.press("ArrowLeft");
  await page.keyboard.press("ArrowLeft");
  await expect.poll(() => visibleSlot(page)).toBe("1");
  await expect(page.getByRole("button", { name: /双页/ })).toBeVisible();
});

test("pressing again while the page is still turning does not lose a turn", async ({ page }) => {
  await openReader(page, { pageNo: 2 });
  await expect.poll(() => visibleSlot(page)).toBe("2,3");
  // 画面刚滚到「4」、滚动事件还没处理完时往回按两下：处理滚动事件会按旧位置算页码，不能盖掉第一下的结果
  await page.evaluate(() => new Promise((resolve) => {
    const press = (key) => document.body.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true, cancelable: true }));
    document.addEventListener("scroll", () => {
      press("ArrowLeft");
      requestAnimationFrame(() => setTimeout(() => {
        press("ArrowLeft");
        resolve();
      }));
    }, { capture: true, once: true });
    press("ArrowRight");
  }));
  await expect.poll(() => visibleSlot(page)).toBe("1");
});

test("double page swaps the pair when reading right to left", async ({ page }) => {
  await openReader(page, { reversed: true, pageNo: 2 });
  await expect.poll(() => slots(page)).toEqual(["5", "4", "3,2", "1"]);
  await expect.poll(() => visibleSlot(page)).toBe("3,2");
});

test("double page without separate cover pairs from page one", async ({ page }) => {
  await openReader(page, { cover: false });
  await expect.poll(() => slots(page)).toEqual(["1,2", "3", "4", "5"]);
});

test("double page falls back to single page in a narrow window", async ({ page }) => {
  await openReader(page, { pageNo: 2 });
  await expect.poll(() => slots(page)).toEqual(["1", "2,3", "4", "5"]);
  await page.setViewportSize({ width: 700, height: 900 });
  await expect.poll(() => slots(page)).toEqual(["1", "2", "3", "4", "5"]);
});
