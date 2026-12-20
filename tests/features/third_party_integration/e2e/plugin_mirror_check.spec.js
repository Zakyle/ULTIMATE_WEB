const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护插件配置里的「镜像站地址」：保存后检测一次，用不了时说明原因。
 * - 测试步骤:
 *   1. 填镜像站并保存：能用时提示可以使用；用不了时显示插件给的原因。
 *   2. 留空保存时不检测。
 * - 历史变更:
 *   - 2026-12-21: 新增。
 */
const ok = (data) => ({ json: { code: 200, msg: "成功", data } });
const PROBLEM = "镜像站 https://mirror.example 用不了：HTTP 503。已自动改用 https://e-hentai.org。";

async function openConfig(page) {
  const state = { saved: [], probes: 0, problem: "" };
  await page.route("**/api/v1/comic/third-party/config", (route) => {
    if (route.request().method() === "POST") {
      state.saved.push(route.request().postDataJSON());
      return route.fulfill(ok({}));
    }
    return route.fulfill(
      ok({
        config_order: ["ehentai"],
        schema: { ehentai: { label: "E-Hentai", fields: [{ key: "enabled", type: "boolean", label: "启用" }, { key: "mirror_url", type: "text", label: "镜像站地址（可选）" }] } },
        adapters: { ehentai: { enabled: true, mirror_url: "" } },
        plugins: [{ plugin_id: "comic.ehentai", config_key: "ehentai", name: "E-Hentai" }],
      })
    );
  });
  await page.route("**/api/v1/comic/third-party/ehentai/health-status**", (route) => {
    state.probes += route.request().url().includes("probe=1") ? 1 : 0;
    return route.fulfill(ok({ configured: true, mirror_url: "https://mirror.example", mirror_problem: state.problem ? "HTTP 503" : "", message: state.problem }));
  });
  await page.goto("/config/third-party/ehentai");
  return state;
}

for (const [name, viewport] of [["desktop", { width: 1280, height: 800 }], ["mobile", { width: 390, height: 844 }]]) {
  test.describe(name, () => {
    test.use({ viewport });

    test("mirror is checked after saving", async ({ page }) => {
      const state = await openConfig(page);
      const input = page.getByLabel("镜像站地址（可选）");
      const save = page.getByRole("button", { name: "保存配置" });

      await expect(input).toBeVisible();
      await save.click();
      await expect.poll(() => state.saved.length).toBe(1);
      await expect(save).toBeEnabled();
      expect(state.probes).toBe(0);

      await input.fill("https://mirror.example");
      await save.click();
      await expect(page.getByText("镜像站可以使用")).toBeVisible();
      expect(state.saved[1].config.mirror_url).toBe("https://mirror.example");
      expect(state.probes).toBe(1);

      state.problem = PROBLEM;
      await save.click();
      await expect(page.getByText(PROBLEM)).toBeVisible();
    });
  });
}
