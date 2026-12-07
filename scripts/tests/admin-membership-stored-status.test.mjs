import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import test from 'node:test';

const source = fs.readFileSync('assets/js/admin.js', 'utf8');
const start = source.indexOf('function getMemberActivityStatus(');
const end = source.indexOf('\nfunction getMemberReportRows(', start);
assert.ok(start >= 0 && end > start, 'Admin membership status helper exists');
const context = vm.createContext({});
vm.runInContext(source.slice(start, end), context);

test('Admin membership status reads the stored database value', () => {
  assert.equal(context.getMemberActivityStatus({ status: 'active', expiry: '2000-01-01' }), 'Active');
  assert.equal(context.getMemberActivityStatus({ status: 'expired', expiry: '2099-01-01' }), 'Expired');
  assert.equal(context.getMemberActivityStatus({ status: 'inactive', expiry: '2099-01-01' }), 'Inactive');
  assert.match(source, /getMemberActivityStatus\(m\) === 'Expired'/);
  assert.match(source, /getMemberActivityStatus\(m\) === 'Active'/);
});
