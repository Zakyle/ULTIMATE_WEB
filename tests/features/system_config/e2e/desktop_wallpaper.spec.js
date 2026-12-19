const { test, expect } = require("../../../shared/e2e_helpers");

/**
 * 用例描述:
 * - 用例目的: 看护桌面版的自选壁纸。
 * - 测试步骤:
 *   1. 普通浏览器里没有系统材质，只能选「自选壁纸」和「不透明」。
 *   2. 选一张图片后整个界面透出它，刷新后还在；模糊程度生效。
 *   3. 切到「不透明」再切回来不用重新选图；打不开的文件不影响现有壁纸。
 *   4. 移除后回到原来的背景，刷新也不再出现。
 *   5. 桌面窗口支持系统材质时，选壁纸不改系统材质，移除壁纸后回到原来的云母。
 * - 历史变更:
 *   - 2026-12-19: 新增自选壁纸。
 */
test.use({ viewport: { width: 1280, height: 800 } });

test("desktop wallpaper shows behind the app and survives reload", async ({ page }) => {
  await page.goto("/config");
  const choices = page.getByRole("radiogroup", { name: "窗口背景" });
  const wallpaper = choices.getByRole("radio", { name: /自选壁纸/ });
  const solid = choices.getByRole("radio", { name: /不透明/ });
  await expect(choices.getByRole("radio")).toHaveCount(2);
  await expect(solid).toBeChecked();

  // 现画一张纯红的图
  const red = await page.evaluate(() => {
    const canvas = document.createElement("canvas");
    canvas.width = 64;
    canvas.height = 40;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "#ff0000";
    ctx.fillRect(0, 0, 64, 40);
    return canvas.toDataURL("image/png").split(",")[1];
  });
  const chooser = page.waitForEvent("filechooser");
  await wallpaper.click();
  await (await chooser).setFiles({ name: "red.png", mimeType: "image/png", buffer: Buffer.from(red, "base64") });
  await expect(wallpaper).toBeChecked();

  const html = page.locator("html");
  // 左下角导航的像素（标题栏滚动后会变实，不能拿来量）：底色是半透明的，透出来的红色要明显多于绿色
  const redness = async () => {
    const shot = (await page.screenshot({ clip: { x: 0, y: 798, width: 2, height: 2 } })).toString("base64");
    return page.evaluate(async (data) => {
      const img = new Image();
      img.src = `data:image/png;base64,${data}`;
      await img.decode();
      const canvas = document.createElement("canvas");
      const ctx = canvas.getContext("2d");
      ctx.drawImage(img, 0, 0);
      const [r, g] = ctx.getImageData(0, 0, 1, 1).data;
      return r - g;
    }, shot);
  };
  await expect.poll(redness).toBeGreaterThan(40);

  await page.getByLabel("壁纸模糊程度").fill("20");
  await page.reload();
  await expect(html).toHaveClass(/has-wallpaper/);
  await expect(wallpaper).toBeChecked();
  expect(await page.evaluate(() => getComputedStyle(document.body, "::before").filter)).toBe("blur(20px)");
  // 模糊后边角也不露底
  await expect.poll(redness).toBeGreaterThan(40);

  await solid.click();
  await expect(html).not.toHaveClass(/has-wallpaper/);
  await expect.poll(redness).toBeLessThan(20);
  await page.reload();
  await wallpaper.click();
  await expect(html).toHaveClass(/has-wallpaper/);

  await page.getByLabel("选择壁纸图片").setInputFiles({ name: "bad.png", mimeType: "image/png", buffer: Buffer.from("not an image") });
  await expect(page.getByText(/这个文件打不开/)).toBeVisible();
  await expect(html).toHaveClass(/has-wallpaper/);

  await page.getByRole("button", { name: "移除壁纸" }).click();
  await expect(solid).toBeChecked();
  await page.reload();
  await expect(solid).toBeChecked();
  await expect(html).not.toHaveClass(/has-wallpaper/);
});

test("removing the wallpaper returns to the system material", async ({ page }) => {
  // 假装是 Windows 11 的桌面窗口，系统材质记着云母
  await page.addInitScript(() => {
    window.backdropCalls = [];
    window.pywebview = {
      api: {
        capabilities: async () => ({ backdrop: true, backdrop_kind: "mica" }),
        set_backdrop: async (kind) => window.backdropCalls.push(kind),
      },
    };
  });
  await page.goto("/config");
  const choices = page.getByRole("radiogroup", { name: "窗口背景" });
  const mica = choices.getByRole("radio", { name: /云母/ });
  await expect(choices.getByRole("radio")).toHaveCount(4);
  await expect(mica).toBeChecked();

  const png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==";
  await page.getByLabel("选择壁纸图片").setInputFiles({ name: "a.png", mimeType: "image/png", buffer: Buffer.from(png, "base64") });
  await expect(choices.getByRole("radio", { name: /自选壁纸/ })).toBeChecked();
  await expect(page.locator("html")).toHaveClass(/has-wallpaper/);

  await page.getByRole("button", { name: "移除壁纸" }).click();
  await expect(mica).toBeChecked();
  await expect(page.locator("html")).toHaveClass(/has-backdrop/);
  await expect(page.locator("html")).not.toHaveClass(/has-wallpaper/);
  expect(await page.evaluate(() => window.backdropCalls)).toEqual([]);

  await choices.getByRole("radio", { name: /亚克力/ }).click();
  expect(await page.evaluate(() => window.backdropCalls)).toEqual(["acrylic"]);
});
