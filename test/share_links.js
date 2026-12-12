// Share links in the WebAssembly port, in a headless browser:
//   node test/share_links.js SITE [PORT] [SCREENSHOT_DIR]
// A link with ?app= and #code= has to open the app and show the program in
// Code without running it or saving it; F5 then runs it; F8 (Share) has to put
// a link to the same bytes on the clipboard; and a link opened in the same tab
// has to arrive too. What happens inside is read from the kernel's log.
const { spawn } = require('node:child_process');
const path = require('node:path');
const { chromium } = require('playwright');

const SITE = process.argv[2];
const PORT = Number(process.argv[3] || 8938);
const SHOTS = process.argv[4];
const PAGE = `http://127.0.0.1:${PORT}/`;
const WAIT_MS = 60000;
// not ASCII only: the bytes have to come through whole
const PROGRAM = '# Grüße ✓ 日本語 🙂\nSerial.log("the shared program ran: #{"ü✓".bytesize} bytes")\n';
const LOOK = 'Serial.log("hello2.rb saved: #{RubyOS.files.exist?("hello2.rb")}, '
  + 'hello.rb has #{RubyOS.files.read("hello.rb").bytesize} bytes")\n';

const base64url = (text) => Buffer.from(text, 'utf8').toString('base64url');
const logText = (page) => page.evaluate(() => document.getElementById('log').textContent);

async function desktopUp(page) {
  await page.waitForFunction(() => window.rubyosDesktopUp && window.rubyosDesktopUp(), null, { timeout: WAIT_MS });
  await page.waitForTimeout(500);
}

async function logged(page, text) {
  await page.waitForFunction((wanted) => document.getElementById('log').textContent.includes(wanted), text,
    { timeout: WAIT_MS });
  console.log(`ok: ${text}`);
}

function check(condition, what) {
  if (!condition) throw new Error(`not so: ${what}`);
  console.log(`ok: ${what}`);
}

async function shot(page, name) {
  if (SHOTS) await page.locator('#screen').screenshot({ path: path.join(SHOTS, `${name}.png`) });
}

async function arrivalAndShare(browser) {
  const context = await browser.newContext({
    viewport: { width: 1340, height: 900 }, permissions: ['clipboard-read', 'clipboard-write'],
  });
  const page = await context.newPage();
  page.on('pageerror', (error) => { throw error; });

  // hello.rb is a file of every new disk, with another text: the link must not replace it
  await page.goto(`${PAGE}?disk=new&app=system-monitor#code=${base64url(PROGRAM)}&name=hello.rb`);
  await desktopUp(page);
  await logged(page, 'share: the link opens System Monitor');
  await logged(page, `share: opened hello2.rb from the link, ${Buffer.byteLength(PROGRAM)} bytes, not run, not saved`);
  await page.waitForTimeout(1500);
  check(!(await logText(page)).includes('the shared program ran'), 'the program was not run on arrival');
  await shot(page, 'share-arrived');

  await page.locator('#screen').focus();
  await page.keyboard.press('F5');
  await logged(page, 'the shared program ran: 5 bytes');

  await page.keyboard.press('F8');
  await logged(page, 'share: copied a link to hello2.rb');
  await page.waitForTimeout(500);
  const link = await page.evaluate(() => navigator.clipboard.readText());
  check(link === `${PAGE}#code=${base64url(PROGRAM)}&name=hello2.rb`, `the clipboard has the link (${link.length} characters)`);
  const copied = Buffer.from(new URLSearchParams(new URL(link).hash.slice(1)).get('code'), 'base64url').toString('utf8');
  check(copied === PROGRAM, 'the link holds the program, byte for byte');
  await shot(page, 'share-copied');

  // another link in the same tab: only the part after # changes, and the page stays
  await page.evaluate((hash) => { location.hash = hash; }, `code=${base64url(LOOK)}`);
  await logged(page, 'share: opened shared.rb from the link');
  await page.locator('#screen').focus();
  await page.keyboard.press('F5');
  await logged(page, 'hello2.rb saved: false, hello.rb has 81 bytes');
  check((await logText(page)).split('share: the link opens').length === 2, 'the app of ?app= was opened once');
  await shot(page, 'share-second-link');

  await page.evaluate((hash) => { location.hash = hash; }, 'code=!!!not-base64');
  await page.waitForTimeout(1000);
  await shot(page, 'share-unreadable');
  await context.close();
}

// a browser that refuses the clipboard: the link goes to the address bar
async function refusedClipboard(browser) {
  const context = await browser.newContext({ viewport: { width: 1340, height: 900 } });
  const page = await context.newPage();
  await page.addInitScript(() => {
    navigator.clipboard.writeText = () => Promise.reject(new Error('refused'));
  });
  await page.goto(`${PAGE}?disk=new&app=code`);
  await desktopUp(page);
  await logged(page, 'share: the link opens Code');
  await page.locator('#screen').focus();
  await page.keyboard.press('F8');
  await logged(page, 'share: copied a link to hello.rb');
  await page.waitForFunction(() => location.hash.startsWith('#code='), null, { timeout: WAIT_MS });
  check(!page.url().includes('disk=new'), `the address bar has the link, without ?disk=new (${page.url().length} characters)`);
  await context.close();
}

async function run() {
  const browser = await chromium.launch();
  await arrivalAndShare(browser);
  await refusedClipboard(browser);
  await browser.close();
}

const server = spawn('python3', [path.join(__dirname, '..', 'web', 'serve.py'), SITE, String(PORT)], { stdio: 'ignore' });
setTimeout(() => run().then(() => server.kill(), (error) => {
  server.kill();
  console.error(`FAILED: ${error.message}`);
  process.exit(1);
}), 1000);
