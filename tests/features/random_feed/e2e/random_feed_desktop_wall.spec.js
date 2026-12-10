const {
  test,
  expect,
  startApiRequestRecorder,
  hasApiCall,
} = require("../../../shared/e2e_helpers");

// 桌面版随机流：瀑布流墙、滚到底继续加载、点开大图、从大图进详情再返回
test.use({ viewport: { width: 1280, height: 800 } });

async function openWall(page, mode = "comic") {
  await page.addInitScript((targetMode) => {
    window.localStorage.setItem("app_mode", targetMode);
  }, mode);
  await page.goto("/random-feed");
  await expect(page.getByTestId("random-feed-card").first()).toBeVisible();
}

test("desktop random feed shows a multi-column wall and loads more at the bottom", async ({ page }) => {
  const apiRequests = startApiRequestRecorder(page);
  await openWall(page);

  // 多列：卡片分布在不止一个横向位置上
  const lefts = await page.getByTestId("random-feed-card").evaluateAll((nodes) =>
    nodes.map((node) => Math.round(node.getBoundingClientRect().left)),
  );
  expect(new Set(lefts).size).toBeGreaterThan(1);

  const beforeCount = await page.getByTestId("random-feed-card").count();
  const scroller = page.getByTestId("random-feed-scroller");
  await expect
    .poll(async () => {
      await scroller.evaluate((node) => {
        node.scrollTop = node.scrollHeight;
      });
      return page.getByTestId("random-feed-card").count();
    })
    .toBeGreaterThan(beforeCount);

  await page.getByTestId("random-feed-refresh").click();
  await expect
    .poll(() =>
      hasApiCall(
        apiRequests,
        (item) => item.method === "POST" && item.url.includes("/api/v1/feed/session/refresh"),
      ),
    )
    .toBeTruthy();
  await expect(page.getByTestId("random-feed-card").first()).toBeVisible();
});

test("desktop random feed viewer steps with arrow keys and opens detail", async ({ page }) => {
  await openWall(page);

  await page.getByTestId("random-feed-card").first().click();
  const viewer = page.getByRole("dialog");
  await expect(viewer).toBeVisible();
  await expect(viewer).toContainText("1 /");

  await page.keyboard.press("ArrowRight");
  await expect(viewer).toContainText("2 /");
  await page.keyboard.press("Escape");
  await expect(viewer).toBeHidden();

  await page.getByTestId("random-feed-card").first().click();
  await page.getByTestId("random-feed-detail").click();
  await expect.poll(() => new URL(page.url()).pathname).not.toBe("/random-feed");
  await page.goBack();
  await expect.poll(() => new URL(page.url()).pathname).toBe("/random-feed");
  await expect(page.getByTestId("random-feed-card").first()).toBeVisible();
});

test("desktop random feed keeps scroll position after visiting a detail page", async ({ page }) => {
  await openWall(page);
  const scroller = page.getByTestId("random-feed-scroller");

  await expect
    .poll(async () => {
      await scroller.evaluate((node) => {
        node.scrollTop = node.scrollHeight;
      });
      return scroller.evaluate((node) => node.scrollHeight - node.clientHeight);
    })
    .toBeGreaterThan(900);
  await scroller.evaluate((node) => {
    node.scrollTop = 800;
  });
  await expect.poll(() => scroller.evaluate((node) => node.scrollTop)).toBe(800);

  // 在窗口中间右键（不用 locator 点卡片：那样会先把卡片滚进视野，改掉滚动位置）
  const box = await scroller.boundingBox();
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2, { button: "right" });
  await page.getByText("查看详情", { exact: true }).click();
  await expect.poll(() => new URL(page.url()).pathname).not.toBe("/random-feed");

  await page.goBack();
  await expect.poll(() => new URL(page.url()).pathname).toBe("/random-feed");
  // 上方图片晚加载时浏览器的滚动锚定会让位置差几个像素（看到的内容不变），允许小误差
  await expect.poll(() => scroller.evaluate((node) => Math.abs(Math.round(node.scrollTop) - 800))).toBeLessThanOrEqual(24);
});

test("desktop random feed works in video mode", async ({ page }) => {
  await openWall(page, "video");
  await expect(page.getByRole("heading", { name: "视频随机流" })).toBeVisible();
  await page.getByTestId("random-feed-card").first().click();
  await page.getByTestId("random-feed-detail").click();
  await expect.poll(() => new URL(page.url()).pathname).toMatch(/^\/video(\/|-.+)/);
});
