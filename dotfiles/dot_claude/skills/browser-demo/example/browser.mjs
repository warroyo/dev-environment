export default async ({ page, scene, hold, terminalScene }) => {
  await page.goto('https://github.com/warroyo/dev-environment/pull/77');
  scene('pull-request');
  await hold(4);

  // The terminal is mid-demo: go on when it gets to its last scene.
  await terminalScene('done');

  scene('files');
  await page.getByRole('link', { name: /Files changed/ }).first().click();
  await page.waitForURL(/\/(files|changes)/);
  await hold(4);
};
