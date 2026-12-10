const {
  test,
  expect,
  startApiRequestRecorder,
  hasApiCall,
} = require("../../../shared/e2e_helpers");

const PRIMARY_VIDEO_ID = "VA900001";
const VIDEO_TITLE = "Seed Video";

// 直接调接口恢复，和回收站页面长什么样（手机版 / 桌面版）无关
async function restoreVideoIfInTrash(page) {
  await page.request
    .put(`${process.env.E2E_BACKEND_BASE_URL || "http://127.0.0.1:5010"}/api/v1/video/trash/restore`, { data: { video_id: PRIMARY_VIDEO_ID } })
    .catch(() => {});
}

test("video detail page updates score via API", async ({ page }) => {
  const apiRequests = startApiRequestRecorder(page);

  await page.goto(`/video/${PRIMARY_VIDEO_ID}`);
  await expect(page.locator(".video-title, .detail-title").first()).toContainText(VIDEO_TITLE);

  const rateOptions = page.getByRole("radio");
  const optionCount = await rateOptions.count();
  let targetIndex = -1;
  for (let index = 0; index < optionCount; index += 1) {
    const checked = await rateOptions.nth(index).getAttribute("aria-checked");
    if (checked !== "true") {
      targetIndex = index;
      break;
    }
  }
  if (targetIndex < 0) {
    targetIndex = 0;
  }
  const rateComponent = rateOptions.nth(targetIndex);
  await rateComponent.click();

  await expect
    .poll(
      () =>
        hasApiCall(
          apiRequests,
          (item) => item.url.includes("/api/v1/video/score") && item.method === "PUT",
        ),
      { timeout: 5000 },
    )
    .toBeTruthy();
});

test("video detail page toggles favorite via API", async ({ page }) => {
  const apiRequests = startApiRequestRecorder(page);

  await page.goto(`/video/${PRIMARY_VIDEO_ID}`);
  await expect(page.locator(".video-title, .detail-title").first()).toContainText(VIDEO_TITLE);

  // 操作栏里的收藏按钮（桌面版没有顶栏，顶栏的收藏图标不显示）
  const favoriteButton = page.locator(".detail-action-strip .favorite-action");
  await favoriteButton.click();

  await expect
    .poll(
      () =>
        hasApiCall(
          apiRequests,
          (item) => item.url.includes("/api/v1/list/video/favorite/toggle") && item.method === "PUT",
        ),
      { timeout: 5000 },
    )
    .toBeTruthy();
});

test("video detail page moves to trash via API", async ({ page }) => {
  const apiRequests = startApiRequestRecorder(page);

  await restoreVideoIfInTrash(page);

  try {
    await page.goto(`/video/${PRIMARY_VIDEO_ID}`);
    await expect(page.locator(".video-title, .detail-title").first()).toContainText(VIDEO_TITLE);

    const trashButton = page.getByRole("button", { name: "删除" });
    await trashButton.click();

    await page.waitForTimeout(300);

    // 手机版是 Vant 确认框，桌面版是 Fluent 对话框
    const confirmButton = page.locator(".van-dialog__confirm, .f-dialog [data-role=\"primary\"]").first();
    await confirmButton.waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
    if (await confirmButton.isVisible().catch(() => false)) {
      await confirmButton.click();
    }

    await expect
      .poll(
        () =>
          hasApiCall(
            apiRequests,
            (item) => item.url.includes("/api/v1/video/trash/move") && item.method === "PUT",
          ),
        { timeout: 8000 },
      )
      .toBeTruthy();
  } finally {
    try {
      await restoreVideoIfInTrash(page);
    } catch {
      // cleanup should not turn a validated main assertion into a false negative
    }
  }
});

test("video detail page tag click navigates to library with filter", async ({ page }) => {
  await page.goto(`/video/${PRIMARY_VIDEO_ID}`);
  await expect(page.locator(".video-title, .detail-title").first()).toContainText(VIDEO_TITLE);

  const tagItem = page.locator(".tag-item").first();
  if (await tagItem.isVisible().catch(() => false)) {
    await tagItem.click();
    await expect(page).toHaveURL(/\/library/);
  }
});
