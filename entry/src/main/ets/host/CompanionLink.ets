import { normalize } from './Origin';

const ID: string = '[A-Za-z0-9_-]{1,64}';
const LINK: RegExp = new RegExp(
  '^agencyos://companion/v1#([0-9]{10})!(?:map|sheet|dice|clues|combat|keeper)!' +
  '(https?://[a-z0-9.-]+(?::[0-9]{1,5})?)!' +
  '(?:/(?:workspace/tables|coc/rooms)/' + ID + '|/field/' + ID + '(?:![a-f0-9]{32})?)$'
);

// Compare this hint to the selected server; never connect from it. The Web
// client rechecks freshness and the current TA branch before navigating.
export function pairOrigin(raw: string, debug: boolean): string {
  if (!raw || raw.length > 150) return '';
  const match = LINK.exec(raw);
  if (!match) return '';
  const age = Math.floor(Date.now() / 1000) - Number(match[1]);
  if (age < -30 || age >= 300) return '';
  const origin = match[2];
  return normalize(origin, debug) === origin ? origin : '';
}
