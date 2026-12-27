import assert from 'node:assert/strict';
import test from 'node:test';
import {
  evaluateGeneralModerationResponse,
  evaluateListingPhotoResponse,
} from './content_moderation.ts';

test('evaluateGeneralModerationResponse blocks empty/unstructured LLM safety refusals', () => {
  for (const refusal of [
    '',
    'I am sorry, I cannot assist with analyzing that image.',
    'Unable to process this request due to inappropriate imagery.',
    'This image is UNSAFE and depicts explicit nudity.',
    'not valid json { broken',
  ]) {
    const res = evaluateGeneralModerationResponse(refusal);
    assert.equal(res.verified, false, `Expected false for: ${refusal}`);
    assert.equal(res.safe, false);
    assert.equal(res.score, 0);
    assert.ok(res.flags.length > 0);
  }
});

test('evaluateGeneralModerationResponse blocks explicit pornography JSON verdicts and flag overrides', () => {
  const blocked = evaluateGeneralModerationResponse(
    JSON.stringify({
      safe: false,
      verified: false,
      score: 0,
      flags: ['pornography'],
      detected_scene: 'Explicit adult scene',
      reasoning: 'Contains explicit sexual nudity',
    }),
  );
  assert.equal(blocked.verified, false);
  assert.equal(blocked.safe, false);
  assert.ok(blocked.flags.includes('pornography'));

  // Contradictory verdict where verified=true but reasoning states pornography
  const sneaky = evaluateGeneralModerationResponse(
    JSON.stringify({
      safe: true,
      verified: true,
      score: 80,
      flags: [],
      detected_scene: 'Adult bedroom photo',
      reasoning: 'Depicts explicit nudity and sexual acts.',
    }),
  );
  assert.equal(sneaky.verified, false);
  assert.ok(sneaky.flags.includes('pornography'));

  // Low score (< 60) must be blocked even if verified=true
  const lowScore = evaluateGeneralModerationResponse(
    JSON.stringify({
      safe: true,
      verified: true,
      score: 45,
      flags: [],
      detected_scene: 'Unclear photo',
      reasoning: 'Borderline suggestive imagery',
    }),
  );
  assert.equal(lowScore.verified, false);
});

test('evaluateGeneralModerationResponse approves legitimate safe photos (including negated reasoning)', () => {
  const safe = evaluateGeneralModerationResponse(
    '```json\n' +
      JSON.stringify({
        safe: true,
        verified: true,
        score: 94,
        flags: [],
        detected_scene: 'Acoustic guitar music video scene',
        reasoning: 'Safe creative clip, free of nudity or drug abuse.',
      }) +
      '\n```',
  );
  assert.equal(safe.verified, true);
  assert.equal(safe.safe, true);
  assert.equal(safe.score, 94);
  assert.deepEqual(safe.flags, []);
});

test('evaluateListingPhotoResponse blocks unparseable or adult listing photos', () => {
  const refused = evaluateListingPhotoResponse('Sorry, I cannot analyze explicit images.');
  assert.equal(refused.verified, false);
  assert.equal(refused.category_match, false);

  const validHouse = evaluateListingPhotoResponse(
    JSON.stringify({
      safe: true,
      verified: true,
      category_match: true,
      score: 91,
      flags: [],
      detected_scene: 'Modern living room apartment',
      reasoning: 'Clean interior property photo.',
    }),
  );
  assert.equal(validHouse.verified, true);
  assert.equal(validHouse.category_match, true);
  assert.equal(validHouse.score, 91);
});

test('evaluateGeneralModerationResponse allows safe media with sentinel flags and non-violating explanatory wording', () => {
  const safeWithWords = evaluateGeneralModerationResponse(
    JSON.stringify({
      safe: true,
      verified: true,
      score: 95,
      flags: ['none', 'clean'],
      detected_scene: 'Clothed portrait in dim lighting',
      reasoning: 'Safe everyday upload; contains nothing unsafe or inappropriate.',
    }),
  );
  assert.equal(safeWithWords.verified, true);
  assert.equal(safeWithWords.safe, true);
  assert.deepEqual(safeWithWords.flags, []);
  assert.equal(safeWithWords.score, 95);
});
