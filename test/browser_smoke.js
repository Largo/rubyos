// Boots the WebAssembly port in a headless browser and uses it a little:
//   node test/browser_smoke.js SITE   (SITE: what wasm/build.sh or web/assemble.sh made)
// The desktop has to come up, the network has to get its address from the
// page, Paint's fill tool has to fill and return, the Ruby prompt has to
// answer, an https address has to be fetched (from an answer made up here), and
// a file has to survive a reload. What happens inside is read from
// the kernel's log, which the page shows: Serial.log writes there.
const { spawn } = require('node:child_process');
const path = require('node:path');
const { chromium } = require('playwright');

const SITE = process.argv[2];
const PORT = 8937;
const URL = `http://127.0.0.1:${PORT}/?disk=new`;
const TERMINAL_ICON = [66, 46]; // on the 1280x720 screen
const PAINT_ICON = [170, 46];
const PAINT_FILL_TOOL = [416, 317];
const PAINT_PAPER = [768, 305];
const WAIT_MS = 60000;

async function desktopUp(page) {
  await page.waitForFunction(() => window.rubyosDesktopUp && window.rubyosDesktopUp(), null, { timeout: WAIT_MS });
  await page.waitForTimeout(500);
}

// where a point of the 1280x720 screen is on the page
async function onPage(page, [x, y]) {
  const box = await page.locator('#screen').boundingBox();
  return [box.x + ((x * box.width) / 1280), box.y + ((y * box.height) / 720)];
}

async function openPrompt(page) {
  await page.mouse.dblclick(...await onPage(page, TERMINAL_ICON));
  await page.waitForTimeout(700);
  await page.keyboard.type('irb\n', { delay: 20 });
}

// the brightness (0..765) of a point of the screen
function brightness(page, [x, y]) {
  return page.evaluate(([left, top]) => {
    const [red, green, blue] = document.getElementById('screen').getContext('2d').getImageData(left, top, 1, 1).data;
    return red + green + blue;
  }, [x, y]);
}

// Fills the white paper with the dark first color. This once froze the whole
// desktop: the fill worked on a copy of the picture and never ended.
async function fillInPaint(page) {
  await page.mouse.dblclick(...await onPage(page, PAINT_ICON));
  await page.waitForTimeout(1000);
  if (await brightness(page, PAINT_PAPER) < 700) throw new Error('Paint did not open with white paper');
  await page.mouse.click(...await onPage(page, PAINT_FILL_TOOL));
  await page.waitForTimeout(300);
  await page.mouse.click(...await onPage(page, PAINT_PAPER));
  await page.waitForFunction(([left, top]) => {
    const [red, green, blue] = document.getElementById('screen').getContext('2d').getImageData(left, top, 1, 1).data;
    return red + green + blue < 150;
  }, PAINT_PAPER, { timeout: WAIT_MS });
  console.log('ok: Paint filled the paper');
}

async function logged(page, text) {
  await page.waitForFunction((wanted) => document.getElementById('log').textContent.includes(wanted), text,
    { timeout: WAIT_MS });
  console.log(`ok: ${text}`);
}

// the answer to a DNS question: the name has the address 192.0.2.1
function dnsAnswer(question) {
  const answer = Buffer.concat([question, Buffer.from([0xC0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 192, 0, 2, 1])]);
  answer[2] |= 0x80;
  answer[7] = 1; // one record
  return answer;
}

// The servers are made up here, so that the test needs no network. The page
// has to ask for exactly the address that RubyOS was given.
async function fetchOverHttps(page) {
  const headers = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*' };
  await page.route('https://cloudflare-dns.com/**', (route) => (route.request().method() === 'OPTIONS'
    ? route.fulfill({ status: 204, headers })
    : route.fulfill({ headers, contentType: 'application/dns-message', body: dnsAnswer(route.request().postDataBuffer()) })));
  await page.route('https://secure.test/page?n=1', (route) => route.fulfill({ headers, body: 'forty-two' }));
  await page.keyboard.type('Serial.log("https says " + fetch("https://secure.test/page?n=1"))\n', { delay: 20 });
  await logged(page, 'https says forty-two');
}

async function run() {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1340, height: 900 } });
  page.on('pageerror', (error) => { throw error; });

  await page.goto(URL);
  await desktopUp(page);
  await logged(page, 'New disk formatted');
  await logged(page, 'net: address 10.0.2.15');
  await fillInPaint(page);
  await openPrompt(page);
  await page.keyboard.type('Serial.log("six times seven is #{6 * 7}")\n', { delay: 20 });
  await logged(page, 'six times seven is 42');
  await fetchOverHttps(page);
  await page.keyboard.type('files["smoke.txt"] = "kept"\n', { delay: 20 });
  await page.waitForTimeout(2000); // the disk task writes it, the page stores the disk

  await page.goto(URL.replace('?disk=new', ''));
  await desktopUp(page);
  await logged(page, 'On disk');
  await openPrompt(page);
  await page.keyboard.type('Serial.log("smoke.txt was #{files["smoke.txt"]}")\n', { delay: 20 });
  await logged(page, 'smoke.txt was kept');
  await browser.close();
}

const server = spawn('python3', [path.join(__dirname, '..', 'web', 'serve.py'), SITE, String(PORT)], { stdio: 'ignore' });
setTimeout(() => run().then(() => server.kill(), (error) => {
  server.kill();
  console.error(`FAILED: ${error.message}`);
  process.exit(1);
}), 1000);
