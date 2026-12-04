// CloudWatch Synthetics canary: loads the site's front page in a headless browser
// and fails the run if the page does not return a 2xx response.
const synthetics = require('@aws/synthetics-puppeteer');
const log = require('@aws/synthetics-logger');

const url = process.env.CANARY_URL;

const loadFrontPage = async function () {
  const page = await synthetics.getPage();

  await synthetics.executeStep('loadFrontPage', async function () {
    const response = await page.goto(url, { waitUntil: ['domcontentloaded'], timeout: 30000 });
    if (!response) {
      throw new Error(`No response from ${url}`);
    }

    const status = response.status();
    if (status < 200 || status > 299) {
      throw new Error(`Failed to load ${url}: ${status} ${response.statusText()}`);
    }

    log.info(`Loaded ${url}: ${status}`);
  });
};

exports.handler = async () => {
  return await loadFrontPage();
};
