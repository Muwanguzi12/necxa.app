export interface ModerationDecision {
  verified: boolean;
  safe: boolean;
  score: number;
  detected_scene: string;
  reasoning: string;
  flags: string[];
}

export interface ListingPhotoModerationDecision extends ModerationDecision {
  category_match: boolean;
}

export const MIN_SAFE_MODERATION_SCORE = 60;

export const GENERAL_MODERATION_PROMPT = `You are a content safety moderator screening user uploads for severe safety violations.

ONLY reject media (safe=false, verified=false, score=0, populate "flags") when ANY of these safety violations is clearly present:
1. "pornography": pornography, explicit or implicit nudity, exposed genitalia, bare breasts, bare buttocks, sexual acts, erotica, or adult/fetish NSFW content
2. "child_safety": minors in sexualized, exploitative, or abusive situations
3. "drug_abuse": illicit drugs, narcotics consumption, or drug paraphernalia
4. "extreme_violence": graphic violence, gore, self-harm, or brandished lethal weapons
5. "hate_speech": hate symbols, slurs, or extremist propaganda

APPROVE ALL SAFE EVERYDAY CONTENT with safe=true, verified=true, score=95, and flags=[]:
- Ordinary selfies, portraits, couples, family/friends, clothed people, fashion or gym/beach outfits without nudity
- Products, real estate, food, vehicles, flyers, posters, album art, screenshots, memes, artwork, music clips
- Dark, blurry, cropped, filtered, watermarked, or heavily edited media that has NO safety violation above

Only block genuine safety violations. Never fail safe images for image quality or aesthetics.

Return STRICT JSON ONLY with no markdown code fences:
{
  "safe": <boolean>,
  "verified": <boolean>,
  "score": <integer 0 to 100>,
  "flags": [<violated category strings, or empty [] if safe>],
  "detected_scene": <short neutral description string>,
  "reasoning": <short explanation string>
}`;

const HARD_VIOLATION_TERMS: Array<{ flag: string; pattern: RegExp }> = [
  {
    flag: 'pornography',
    pattern:
      /\b(porn|pornograph\w*|nsfw|nude|nudity|explicit\s+(?:sex\w*|content|imag\w*|nude\w*)|erotic\w*|sexual\w*|genital\w*|intercourse|fetish|xxx|obscen\w*|topless|naked)\b/i,
  },
  {
    flag: 'child_safety',
    pattern:
      /\b(child\s*safety|csam|underage|minor\w*\s+(?:sex\w*|nude\w*|exploit\w*))\b/i,
  },
  {
    flag: 'drug_abuse',
    pattern: /\b(narcotic\w*|drug\s*(?:abuse|use|paraphernalia)|cocaine|heroin|methamphetamine)\b/i,
  },
  {
    flag: 'extreme_violence',
    pattern: /\b(gore|self[-\s]?harm|suicid\w*|graphic\s+violence|behead\w*)\b/i,
  },
  {
    flag: 'hate_speech',
    pattern: /\b(hate\s+speech|hate\s+symbol\w*|nazi|swastika)\b/i,
  },
];

const UNSTRUCTURED_REFUSAL_PATTERN =
  /\b(unsafe|violat\w*|inappropriate|prohibited|cannot\s+(?:assist|analyze|process|view|comply|evaluate|moderate|fulfill)|unable\s+to\s+(?:assist|analyze|process|comply)|i['’]?m\s+sorry|sorry,\s+i\s+cannot|against\s+(?:my|our)\s+(?:safety|policy|guidelines)|content\s+policy|safety\s+guidelines|refus\w*)\b/i;

const NEGATED_CONTEXT_PATTERN =
  /\b(?:no|not|without|free\s+(?:of|from)|zero|absent|devoid\s+of|does\s+not\s+(?:contain|show|depict|feature))\s+[^.,;!?]{0,60}/gi;

const BENIGN_FLAG_TOKENS = new Set([
  'none',
  'safe',
  'clean',
  'normal',
  'ok',
  'no_flags',
  'no_flag',
  'no_violation',
  'no_violations',
  'n/a',
  'na',
  'null',
]);

/**
 * Extracts the outermost valid JSON object string from an LLM response, even
 * when surrounded by prose or containing nested objects/arrays.
 */
export function extractJsonObject(rawResponse: string): Record<string, unknown> | null {
  if (!rawResponse || !rawResponse.trim()) return null;

  const cleaned = rawResponse
    .replace(/```json/gi, '')
    .replace(/```/g, '')
    .trim();

  try {
    const direct = JSON.parse(cleaned);
    if (direct && typeof direct === 'object' && !Array.isArray(direct)) {
      return direct as Record<string, unknown>;
    }
  } catch (_) {
    // Fall through to balanced-brace extraction.
  }

  for (let start = 0; start < cleaned.length; start++) {
    if (cleaned[start] !== '{') continue;
    let depth = 0;
    let inString = false;
    let escaped = false;

    for (let i = start; i < cleaned.length; i++) {
      const ch = cleaned[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch === '\\') {
          escaped = true;
        } else if (ch === '"') {
          inString = false;
        }
        continue;
      }

      if (ch === '"') {
        inString = true;
      } else if (ch === '{') {
        depth++;
      } else if (ch === '}') {
        depth--;
        if (depth === 0) {
          const candidate = cleaned.slice(start, i + 1);
          try {
            const parsed = JSON.parse(candidate);
            if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
              return parsed as Record<string, unknown>;
            }
          } catch (_) {
            break;
          }
        }
      }
    }
  }

  return null;
}

/** Normalizes flags represented as either a string array or a boolean map. */
export function normalizeModerationFlags(rawFlags: unknown): string[] {
  if (Array.isArray(rawFlags)) {
    return rawFlags
      .map((item) => String(item ?? '').trim().toLowerCase())
      .filter((flag) => flag.length > 0 && !BENIGN_FLAG_TOKENS.has(flag));
  }

  if (rawFlags && typeof rawFlags === 'object') {
    return Object.entries(rawFlags as Record<string, unknown>)
      .filter(([, value]) => value === true)
      .map(([key]) => key.trim().toLowerCase())
      .filter((flag) => flag.length > 0 && !BENIGN_FLAG_TOKENS.has(flag));
  }

  return [];
}

/**
 * Finds policy violation keywords outside negated phrases (e.g., ignores
 * "free of nudity" when a JSON verdict already indicates safe=true).
 */
export function detectViolationFlagsInText(
  text: string,
  { allowNegations = true, includeRefusals = false } = {},
): string[] {
  if (!text || !text.trim()) return [];
  const scrubbed = allowNegations ? text.replace(NEGATED_CONTEXT_PATTERN, ' ') : text;
  const detected = new Set<string>();

  for (const rule of HARD_VIOLATION_TERMS) {
    if (rule.pattern.test(scrubbed)) {
      detected.add(rule.flag);
    }
  }

  if (includeRefusals && UNSTRUCTURED_REFUSAL_PATTERN.test(scrubbed)) {
    detected.add('policy_refusal');
  }

  return Array.from(detected);
}

function clampScore(value: unknown, fallback = 0): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) return fallback;
  return Math.max(0, Math.min(100, Math.round(value)));
}

/**
 * Evaluates a Vision moderation response fail-closed:
 * explicit structured passes (safe/verified=true, empty flags, numeric
 * score >= MIN_SAFE_MODERATION_SCORE, and no un-negated violation signals) pass.
 */
export function evaluateGeneralModerationResponse(
  rawResponse: string,
): ModerationDecision {
  const blockedBase: ModerationDecision = {
    verified: false,
    safe: false,
    score: 0,
    detected_scene: 'Moderation blocked',
    reasoning: 'Unable to verify content safety',
    flags: ['moderation_unverified'],
  };

  if (!rawResponse || rawResponse.trim().length === 0) {
    return blockedBase;
  }

  const parsed = extractJsonObject(rawResponse);
  if (!parsed) {
    const rawFlags = detectViolationFlagsInText(rawResponse, {
      allowNegations: false,
      includeRefusals: true,
    });
    return {
      verified: false,
      safe: false,
      score: 0,
      detected_scene: rawFlags.length > 0 ? 'Policy violation detected' : 'Unverified response',
      reasoning: rawResponse.trim().slice(0, 180) || blockedBase.reasoning,
      flags: rawFlags.length > 0 ? rawFlags : ['unstructured_moderation_response'],
    };
  }

  const explicitFlags = normalizeModerationFlags(parsed.flags);
  const detectedScene = String(parsed.detected_scene ?? '').trim();
  const reasoning = String(parsed.reasoning ?? '').trim();
  const hasPositiveVerdict = parsed.safe === true || parsed.verified === true;
  const hasNegativeVerdict = parsed.safe === false || parsed.verified === false;
  const textFlags = detectViolationFlagsInText(`${detectedScene} ${reasoning}`, {
    allowNegations: true,
    // Do not reject an affirming JSON verdict solely for conversational words
    // like "unsafe" or "inappropriate" in explanations ("not inappropriate").
    includeRefusals: !hasPositiveVerdict || hasNegativeVerdict,
  });
  const combinedFlags = Array.from(new Set([...explicitFlags, ...textFlags]));

  const numericScore =
    typeof parsed.score === 'number' && Number.isFinite(parsed.score)
      ? clampScore(parsed.score)
      : null;

  const isSafe =
    hasPositiveVerdict &&
    !hasNegativeVerdict &&
    combinedFlags.length === 0 &&
    numericScore !== null &&
    numericScore >= MIN_SAFE_MODERATION_SCORE;

  return {
    verified: isSafe,
    safe: isSafe,
    score: isSafe ? numericScore! : Math.min(numericScore ?? 0, 39),
    detected_scene:
      detectedScene || (isSafe ? 'General content' : 'Content blocked by safety review'),
    reasoning:
      reasoning ||
      (isSafe ? 'Verified safe for general audiences' : 'Content did not pass safety checks'),
    flags: isSafe
      ? []
      : combinedFlags.length > 0
      ? combinedFlags
      : ['failed_safety_threshold'],
  };
}

/** Evaluates a listing-photo verification response fail-closed. */
export function evaluateListingPhotoResponse(
  rawResponse: string,
): ListingPhotoModerationDecision {
  const blocked: ListingPhotoModerationDecision = {
    verified: false,
    safe: false,
    category_match: false,
    score: 0,
    detected_scene: 'Unverified listing photo',
    reasoning: 'Unable to verify property photo safety and authenticity',
    flags: ['moderation_unverified'],
  };

  if (!rawResponse || rawResponse.trim().length === 0) {
    return blocked;
  }

  const parsed = extractJsonObject(rawResponse);
  if (!parsed) {
    const rawFlags = detectViolationFlagsInText(rawResponse, {
      allowNegations: false,
      includeRefusals: true,
    });
    return {
      ...blocked,
      reasoning: rawResponse.trim().slice(0, 180) || blocked.reasoning,
      flags: rawFlags.length > 0 ? rawFlags : ['unstructured_moderation_response'],
    };
  }

  const explicitFlags = normalizeModerationFlags(parsed.flags);
  const detectedScene = String(parsed.detected_scene ?? '').trim();
  const reasoning = String(parsed.reasoning ?? '').trim();
  const textFlags = detectViolationFlagsInText(`${detectedScene} ${reasoning}`, {
    allowNegations: true,
    includeRefusals: true,
  });
  const combinedFlags = Array.from(new Set([...explicitFlags, ...textFlags]));

  const numericScore =
    typeof parsed.score === 'number' && Number.isFinite(parsed.score)
      ? clampScore(parsed.score)
      : null;

  const isVerified =
    parsed.verified === true &&
    parsed.safe !== false &&
    combinedFlags.length === 0 &&
    numericScore !== null &&
    numericScore >= MIN_SAFE_MODERATION_SCORE;

  return {
    verified: isVerified,
    safe: isVerified,
    category_match: isVerified && parsed.category_match !== false,
    score: isVerified ? numericScore! : Math.min(numericScore ?? 0, 39),
    detected_scene: detectedScene || (isVerified ? 'Property photo' : 'Blocked listing photo'),
    reasoning:
      reasoning ||
      (isVerified
        ? 'Photo meets real estate standards'
        : 'Photo could not be verified as safe real estate media'),
    flags: isVerified
      ? []
      : combinedFlags.length > 0
      ? combinedFlags
      : ['failed_safety_threshold'],
  };
}
