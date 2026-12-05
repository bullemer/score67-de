import test from 'node:test';
import assert from 'node:assert/strict';
import {clockText, periodLabel, eventTime, DelayedStates, shotMs, shotText} from '../backend/score67/static/common.mjs';
const state = () => ({period: 1, period_count: 2, period_length_min: 45,
  clock: {enabled:true, direction:'up', running:true, elapsed_ms:0, started_at:1000}});
test('clock uses elapsed timestamps, compensates delay, and shows added time', () => {
  const s = state();
  assert.equal(clockText(s, 2701000), '45:00');
  assert.equal(clockText(s, 2791000), '45+2');
  assert.equal(clockText(s, 64000 - 3000), '01:00');
  s.period = 2;
  assert.equal(clockText(s, 1000), '45:00');
  s.clock.enabled = false;
  assert.equal(clockText(s, 1000), '');
});
test('countdown clamps to zero and stopped clocks do not move', () => {
  const s = state(); s.clock.direction = 'down';
  assert.equal(clockText(s, 99999999), '00:00');
  s.clock.running = false; s.clock.elapsed_ms = 60000;
  assert.equal(clockText(s, 99999999), '44:00');
});
test('period labels handle minigames and arbitrary formats', () => {
  const s = state();
  assert.equal(periodLabel(s,{half:'H{n}'}), 'H1');
  s.period_count = 1; assert.equal(periodLabel(s,{}), '');
  s.period_count = 8; s.period = 3; assert.equal(periodLabel(s,{}), '3/8');
});
test('delay queues every revision and ignores duplicates and old responses', () => {
  const q = new DelayedStates();
  q.push({match_id:'a',revision:0,server_now:100},3000);
  q.push({match_id:'a',revision:1,server_now:200},3200);
  q.push({match_id:'a',revision:1,server_now:300},3300);
  q.push({match_id:'a',revision:0,server_now:100},3400);
  assert.equal(q.take(2999), null);
  assert.equal(q.take(3000).revision, 0);
  assert.equal(q.take(3200).revision, 1);
  assert.equal(q.take(9999), null);
});

test('basketball countdown keeps full seconds and uses five-minute repeat overtime', () => {
  const s = {...state(), sport:'basketball', period:4, period_count:4, period_length_min:10, overtime_length_min:5};
  s.clock.direction = 'down';
  assert.equal(clockText(s, 1000), '10:00');
  assert.equal(clockText(s, 1001), '10:00');
  assert.equal(clockText(s, 2000), '09:59');
  assert.equal(clockText(s, 601001), '00:00');
  s.period = 5;
  assert.equal(clockText(s, 1000), '05:00');
  assert.equal(periodLabel(s,{}), 'OT1');
  s.period = 6;
  assert.equal(periodLabel(s,{}), 'OT2');
});
test('football extra time continues the minutes, the shootout shows its score', () => {
  const s = {...state(), sport: 'football', overtime_length_min: 15, period: 3};
  const words = {half: '{n}. HZ', extra_time: 'Verl. {n}', 'shootout.short': 'i. E.'};
  assert.equal(clockText(s, 1000), '90:00');
  assert.equal(clockText(s, 1000 + 16 * 60000), '105+1');
  assert.equal(periodLabel(s, words), 'Verl. 1');
  s.period = 4;
  assert.equal(clockText(s, 1000 + 60000), '106:00');
  // Goal in the 2nd minute of the 2nd extra-time half: 107th minute.
  const goal = {type: 'score', period: 4, period_count: 2, period_length_min: 45, period_duration_ms: 900000, clock_ms: 90000};
  assert.equal(eventTime(goal, s, words), '107′');
  assert.equal(eventTime({...goal, period: 2, clock_ms: 0}, s, words), '46′');
  const shootout = {...s, phase: 'shootout', shootout: {score: [4, 3], kicks: []}};
  assert.equal(clockText(shootout, 1000), '4:3');
  assert.equal(periodLabel(shootout, words), 'i. E.');
  assert.equal(eventTime({type: 'shootout_kick', period: 4}, shootout, words), 'i. E.');
});

test('basketball entries show the played game time counting up', () => {
  const s = {sport: 'basketball', period_count: 4, period_length_min: 10, overtime_length_min: 5};
  const entry = (period, clock_ms, period_duration_ms = 600000) =>
    ({type: 'score', period, period_count: 4, period_length_min: 10, period_duration_ms, clock_ms});
  assert.equal(eventTime(entry(1, 94300), s, {}), '01:34');
  assert.equal(eventTime(entry(2, 203000), s, {}), '13:23');
  assert.equal(eventTime(entry(4, 600000), s, {}), '40:00');
  assert.equal(eventTime(entry(5, 61000, 300000), s, {}), '41:01');
  assert.equal(eventTime(entry(6, 0, 300000), s, {}), '45:00');
});

test('shot clock counts down, hides when switched off or the game clock has less time', () => {
  const s = {sport: 'basketball', phase: 'period_running', period: 1, period_count: 4, period_length_min: 1,
    clock: {enabled: true, direction: 'down', running: true, elapsed_ms: 0, started_at: 0},
    shot_clock: {enabled: true, full_s: 24, short_s: 14, remaining_ms: 24000, running: true, started_at: 0}};
  assert.equal(shotMs(s, 4000), 20000);
  assert.equal(shotMs(s, 30000), 0);
  s.shot_clock.started_at = 40000;
  assert.equal(shotMs(s, 40000), null);            // 20 s game < 24 s shot
  s.shot_clock.remaining_ms = 14000;
  assert.equal(shotMs(s, 41000), 13000);
  s.phase = 'break';
  assert.equal(shotMs(s, 41000), null);
  s.phase = 'period_running'; s.shot_clock.enabled = false;
  assert.equal(shotMs(s, 41000), null);
  assert.equal(shotText(13000), '13');
  assert.equal(shotText(4300), '4.3');
  assert.equal(shotText(0), '0');
});
