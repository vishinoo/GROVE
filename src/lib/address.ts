/**
 * An email address as it is said, put back the way it is written.
 *
 * "ttaman at deloitte dot ca" reached Gmail as those four words, twice, from
 * "pull up the email from ttaman at deloitte dot ca on my Mac": the model
 * copied the transcript into the search, Gmail looked for messages containing
 * "at" and "dot", and the email that was there was never found. The
 * recogniser writes addresses the way they are spoken, and nothing between it
 * and Gmail wrote them back.
 *
 * Only a name, "at", and a domain of at least two parts joined by "dot",
 * ending in two to six letters: "meet at noon" and "look at that dot" are not
 * addresses and are left alone.
 */
const SPOKEN = /\b([a-z0-9][a-z0-9._%+-]*)\s+(?:at|@)\s+((?:[a-z0-9-]+\s+(?:dot|\.)\s+)+[a-z]{2,6})\b/gi;

export function writtenAddresses(text: string): string {
  return text.replace(SPOKEN, (_, name: string, domain: string) =>
    `${name}@${domain.replace(/\s+(?:dot|\.)\s+/gi, '.')}`.toLowerCase()
  );
}

/**
 * A web address the model wrote out of a transcript: spoken addresses put
 * back, and spaces in it made legal. Gmail's search fragment reads `+` as a
 * space, and a raw space cut the address off at the first word.
 */
export function cleanUrl(url: string): string {
  const fixed = writtenAddresses(decodeURIComponentSafe(url.trim()));
  return fixed.replace(/\s+/g, fixed.includes('#search/') ? '+' : '%20');
}

function decodeURIComponentSafe(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch {
    return s;
  }
}
