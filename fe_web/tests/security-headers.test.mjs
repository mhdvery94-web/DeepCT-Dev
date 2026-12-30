import test from 'node:test';
import assert from 'node:assert/strict';

async function headersFor(env) {
  const saved = { ...process.env };
  Object.assign(process.env, env);
  try {
    // A fresh query string makes Node evaluate the config again with this env.
    const { default: config } = await import(`../next.config.ts?${encodeURIComponent(JSON.stringify(env))}`);
    const [rule] = await config.headers();
    return Object.fromEntries(rule.headers.map(({ key, value }) => [key, value]));
  } finally {
    process.env = saved;
  }
}

const production = {
  NODE_ENV: 'production',
  LARAVEL_API_BASE_URL: 'http://127.0.0.1:8000',
  PUBLIC_API_BASE_URL: 'https://api.deepct-ai.com',
};

test('production tells browsers to stay on HTTPS for a year', async () => {
  const headers = await headersFor(production);
  assert.equal(headers['Strict-Transport-Security'], 'max-age=31536000');
});

test('production does not publish the internal API address', async () => {
  const headers = await headersFor(production);
  assert.doesNotMatch(headers['Content-Security-Policy'], /127\.0\.0\.1/);
  assert.match(headers['Content-Security-Policy'], /connect-src 'self' https: wss: https:\/\/api\.deepct-ai\.com;/);
});

test('development can still reach the local API over plain HTTP', async () => {
  const headers = await headersFor({ ...production, NODE_ENV: 'development' });
  assert.match(headers['Content-Security-Policy'], /http:\/\/127\.0\.0\.1:8000/);
  assert.equal(headers['Strict-Transport-Security'], undefined);
});
