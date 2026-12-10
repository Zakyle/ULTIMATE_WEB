const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版首页（大图轮播、继续看、最近添加等横排都在首页，本地库只放封面墙）。
 * - 测试步骤:
 *   1. 打开根路径，桌面版跳到 /home；侧边栏第一项是「首页」，第二项是「本地库」。
 *   2. 漫画首页有轮播和「继续读」「最近添加」「评分最高」「随便看看」几排。
 *   3. 切到视频，换成「继续看」。
 *   4. 鼠标按住一排横着拖：这一排滚动了，而且没有因为松手打开卡片。
 *   5. 本地库页不再出现首页的横排。
 * - 历史变更:
 *   - 2026-12-10: 新增桌面版首页。
 */
test("desktop home holds the hero and rows, library stays a plain wall", async ({ page }) => {
  await page.goto("/");
  await expect(page).toHaveURL(/\/home$/);

  const navLinks = page.getByRole("navigation", { name: "主导航" }).getByRole("link");
  await expect(navLinks.nth(0)).toHaveAccessibleName(/首页/);
  await expect(navLinks.nth(1)).toHaveAccessibleName(/本地库/);

  await expect(page.locator(".lib-hero")).toBeVisible();
  for (const title of ["继续读", "最近添加", "评分最高", "随便看看"]) {
    await expect(page.getByRole("heading", { name: title, exact: true })).toBeVisible();
  }

  await page.getByRole("button", { name: /视频/ }).first().click();
  await expect(page.getByRole("heading", { name: "继续看", exact: true })).toBeVisible();

  // 种子数据条目少，一排放得下；挑卡片最多的一排限窄一点，让它能横向滚
  const tracks = page.locator(".lib-strip__track");
  const index = await tracks.evaluateAll((els) => {
    const counts = els.map((el) => el.children.length);
    const best = counts.indexOf(Math.max(...counts));
    els[best].parentElement.style.maxWidth = "360px";
    return best;
  });
  const track = tracks.nth(index);
  await track.scrollIntoViewIfNeeded();
  await expect.poll(() => track.evaluate((el) => el.scrollWidth - el.clientWidth)).toBeGreaterThan(50);
  const box = await track.boundingBox();
  const y = box.y + box.height / 2;
  await page.mouse.move(box.x + box.width - 60, y);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width - 160, y, { steps: 4 });
  await page.mouse.move(box.x + 80, y, { steps: 6 });
  await page.mouse.up();
  await expect.poll(() => track.evaluate((el) => el.scrollLeft)).toBeGreaterThan(50);
  await expect(page).toHaveURL(/\/home$/);

  await page.getByRole("button", { name: /漫画/ }).first().click();
  await page.goto("/library");
  await expect(page.locator(".lib-hero")).toHaveCount(0);
  await expect(page.locator(".media-browse")).toBeVisible();
});
