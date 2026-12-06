const { test } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const root = process.env.TAVORA_COMPILED;

if (!root) {
  throw new Error('TAVORA_COMPILED is not configured');
}

const m = require(path.join(root, 'domain/src/index.js'));
const c = require(path.join(root, 'contracts/src/index.js'));

test('exact cents', () => {
  assert.equal(
    m.formatMoney(
      m.addMoney(
        m.parseMoney('MXN', '0.10'),
        m.parseMoney('MXN', '0.20')
      )
    ),
    '0.30'
  );
});

test('negative cents', () => {
  assert.equal(
    m.formatMoney(m.parseMoney('USD', '-0.01')),
    '-0.01'
  );
});

test('large amount', () => {
  assert.equal(
    m.formatMoney(m.parseMoney('MXN', '99999999999999.99')),
    '99999999999999.99'
  );
});

test('currency mismatch', () => {
  assert.throws(() =>
    m.addMoney(
      m.parseMoney('MXN', '1.00'),
      m.parseMoney('USD', '1.00')
    )
  );
});

test('invalid currency', () => {
  assert.throws(() => m.parseMoney('EUR', '1.00'));
});

test('invalid decimals', () => {
  for (const value of [
    '1e2',
    '1.001',
    'NaN',
    '01.00',
    '1',
    ' 1.00',
  ]) {
    assert.throws(() => m.parseMoney('MXN', value));
  }
});

test('UUID', () => {
  assert.equal(
    c.isUuid('550e8400-e29b-41d4-a716-446655440000'),
    true
  );

  assert.equal(c.isUuid('bad'), false);
});

test('version', () => {
  for (const value of [-1, 1.5, Infinity, '1', NaN]) {
    assert.equal(c.isExpectedVersion(value), false);
  }

  assert.equal(c.isExpectedVersion(0), true);
});

test('sum overflow', () => {
  assert.throws(() =>
    m.addMoney(
      m.parseMoney('MXN', '99999999999999.99'),
      m.parseMoney('MXN', '0.01')
    )
  );
});

test('negative zero canonical', () => {
  assert.equal(
    m.formatMoney(m.parseMoney('MXN', '-0.00')),
    '0.00'
  );
});

test('reject invalid constructed money', () => {
  for (const value of [null, { currency: 'EUR', minor: 1n }, { currency: 'MXN', minor: 1 }, { currency: 'MXN', minor: 10000000000000000n }, { currency: 'MXN', minor: -10000000000000000n }]) {
    assert.throws(() => m.formatMoney(value));
    assert.throws(() => m.addMoney(value, m.parseMoney('MXN', '0.00')));
    assert.throws(() => m.addMoney(m.parseMoney('MXN', '0.00'), value));
  }
});
test('reject cancellation of invalid operands', () => {
  assert.throws(() => m.addMoney({ currency: 'MXN', minor: 10000000000000000n }, { currency: 'MXN', minor: -10000000000000000n }));
});
test('negative sum overflow', () => {
  assert.throws(() => m.addMoney(m.parseMoney('USD', '-99999999999999.99'), m.parseMoney('USD', '-0.01')));
});
