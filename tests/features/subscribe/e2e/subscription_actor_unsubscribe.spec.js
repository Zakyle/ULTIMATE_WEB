const { test, expect } = require("../../../shared/e2e_helpers");

// 桌面版订阅页（窗口够宽时）：顶栏「添加」按钮、Fluent 对话框

function uniqueActorName() {
  return `E2E-Actor-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
}

test("subscribed actor can be unsubscribed from subscription page", async ({ page }) => {
  await page.addInitScript(() => {
    window.localStorage.setItem("app_mode", "video");
  });

  const actorName = uniqueActorName();

  await page.goto("/subscribe");
  await expect(page).toHaveURL(/\/subscribe$/);

  const addButton = page.getByRole("button", { name: "添加" }).first();
  await expect(addButton).toBeVisible();
  await addButton.click();

  const dialog = page.getByRole("dialog");
  const dialogInput = dialog.locator("input").first();
  await expect(dialogInput).toBeVisible();
  await dialogInput.fill(actorName);
  await dialog.getByRole("button", { name: "订阅" }).click();
  await expect(dialog).toBeHidden();

  const actorCard = page
    .getByTestId("subscription-actor-card")
    .filter({ hasText: actorName })
    .first();
  await expect(actorCard).toBeVisible();

  await actorCard.getByTestId("subscription-actor-unsubscribe").click();
  await page.getByRole("dialog").getByRole("button", { name: "取消订阅" }).click();

  await expect(actorCard).toBeHidden();
});

test("actor subscription add dialog can submit a manual actor source", async ({ page }) => {
  await page.addInitScript(() => {
    window.localStorage.setItem("app_mode", "video");
  });

  const actorName = uniqueActorName();
  const subscribeRequests = [];
  let actorList = [];

  await page.route("**/api/v1/actor/list", async (route) => {
    await route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({
        code: 200,
        msg: "成功",
        data: actorList,
      }),
    });
  });

  await page.route("**/api/v1/actor/subscribe", async (route) => {
    const payload = route.request().postDataJSON();
    subscribeRequests.push(payload);
    actorList = [
      {
        id: "actor-manual-source",
        name: payload.name,
        actor_id: payload.actor_refs?.[0]?.actor_id || "",
        actor_refs: payload.actor_refs || [],
        last_work_title: "",
        new_work_count: 0,
      },
    ];

    await route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({
        code: 200,
        msg: "订阅成功",
        data: actorList[0],
      }),
    });
  });

  await page.goto("/subscribe");
  await expect(page).toHaveURL(/\/subscribe$/);

  await page.getByRole("button", { name: "添加" }).first().click();
  await expect(page.getByText("手动指定来源")).toBeVisible();
  await page.getByText("手动指定来源").click();

  const dialog = page.getByRole("dialog");
  const dialogInputs = dialog.locator("input");
  await dialogInputs.nth(0).fill(actorName);
  await dialogInputs.nth(1).fill("video_alpha");
  await dialogInputs.nth(2).fill("https://video_alpha.com/actors/J2EwW");
  await dialog.getByRole("button", { name: "订阅" }).click();

  await expect.poll(() => subscribeRequests.length).toBe(1);
  expect(subscribeRequests[0]).toMatchObject({
    name: actorName,
    actor_refs: [
      {
        platform: "video_alpha",
        actor_id: "J2EwW",
        actor_name: actorName,
        actor_url: "https://video_alpha.com/actors/J2EwW",
      },
    ],
  });

  await expect(
    page.getByTestId("subscription-actor-card").filter({ hasText: actorName })
  ).toBeVisible();
});
