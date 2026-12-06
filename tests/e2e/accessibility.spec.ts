
import { test, expect } from "@playwright/test";
import type { Page } from "@playwright/test";
import AxeBuilder from "@axe-core/playwright";

const wcagTags = [
  "wcag2a",
  "wcag2aa",
  "wcag21a",
  "wcag21aa",
  "wcag22a",
  "wcag22aa",
];

async function auditAccessibility(page: Page) {
  const results = await new AxeBuilder({ page })
    .withTags(wcagTags)
    .analyze();

  expect(
    results.violations,
    JSON.stringify(results.violations, null, 2)
  ).toEqual([]);
}

const viewports = [
  {
    name: "desktop",
    width: 1440,
    height: 900,
  },
  {
    name: "tablet",
    width: 768,
    height: 1024,
  },
  {
    name: "mobile",
    width: 375,
    height: 812,
  },
  {
    name: "small mobile",
    width: 320,
    height: 640,
  },
];

for (const viewport of viewports) {
  test(`accessibility - light - ${viewport.name}`, async ({
    page,
  }) => {
    await page.setViewportSize({
      width: viewport.width,
      height: viewport.height,
    });

    await page.goto("/");

    await expect(page.locator("html")).toHaveAttribute(
      "data-theme",
      "light"
    );

    await expect(
      page.getByRole("button", { name: "Tema oscuro" })
    ).toBeEnabled();

    await page.evaluate(async () => {
      await document.fonts.ready;
    });

    await auditAccessibility(page);
  });

  test(`accessibility - dark - ${viewport.name}`, async ({
    page,
  }) => {
    await page.setViewportSize({
      width: viewport.width,
      height: viewport.height,
    });

    await page.goto("/");

    await page
      .getByRole("button", { name: "Tema oscuro" })
      .click();

    await expect(page.locator("html")).toHaveAttribute(
      "data-theme",
      "dark"
    );

    await page.evaluate(async () => {
      await document.fonts.ready;
    });

    await auditAccessibility(page);
  });
}

test("accessibility - keyboard navigation", async ({
  page,
}) => {
  await page.goto("/");

  const themeButton = page.getByRole("button", {
    name: "Tema oscuro",
  });

  const healthButton = page.getByRole("button", {
    name: "Consultar estado",
  });

  await expect(themeButton).toBeEnabled();

  await page.keyboard.press("Tab");
  await expect(themeButton).toBeFocused();

  await page.keyboard.press("Tab");
  await expect(healthButton).toBeFocused();

  await page.keyboard.press("Shift+Tab");
  await expect(themeButton).toBeFocused();

  await page.keyboard.press("Space");

  await expect(page.locator("html")).toHaveAttribute(
    "data-theme",
    "dark"
  );
});

test("accessibility - semantic structure", async ({
  page,
}) => {
  await page.goto("/");

  await expect(page.locator("html")).toHaveAttribute(
    "lang",
    "es-MX"
  );

  await expect(page.getByRole("main")).toHaveCount(1);

  await expect(
    page.getByRole("heading", { level: 1 })
  ).toHaveCount(1);

  await expect(
    page.getByRole("heading", { level: 1 })
  ).toBeVisible();
});

test("accessibility - health status announcement", async ({
  page,
}) => {
  await page.goto("/");

  await page
    .getByRole("button", { name: "Consultar estado" })
    .click();

  await expect(page.getByRole("status")).toContainText(
    "Proceso web disponible"
  );

  await auditAccessibility(page);
});
