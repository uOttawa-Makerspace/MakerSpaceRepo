import { showToast } from "./toast";

// What the user is told when a request fails. The layout renders the translated texts as data attributes of
// the <html> element (see ApplicationHelper#request_text_attributes).
export function pageText(name: string) {
  return document.documentElement.dataset[name] ?? "";
}

// The JSON body of a response, or null when the text is not JSON (an HTML error page, an empty body).
export function parseBody<Body = unknown>(text: string): Body | null {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

// The fields of a failed request's JSON body that are read here.
interface ErrorBody {
  error?: unknown;
  reference?: string;
}

// What to tell the user about a failed request: the server's `error`, followed by its
// `reference` (the code staff search the logs for) unless the text already quotes it.
// `fallback` is the translated text for a response that carried no reason.
export function serverError(body: unknown, fallback: string): string {
  const message = (body as ErrorBody | null | undefined)?.error;
  if (typeof message !== "string" || message === "") return fallback;
  const reference = (body as ErrorBody).reference;
  return reference && !message.includes(reference)
    ? `${message} [${reference}]`
    : message;
}

// An error whose message is already translated text for the user, never a browser exception message.
export class RequestFailed extends Error {}

// A header of the response, empty when it has none.
function header(response: Response, name: string) {
  return response.headers?.get(name) ?? "";
}

// Sends the request and reads the whole answer: { ok, redirected, contentType, text, requestId }. When the request or the
// reading of its body fails (server unreachable, connection dropped), throws a RequestFailed carrying
// `networkText` (the page's translated text unless given).
export async function requestResult(
  input: RequestInfo | URL,
  init?: RequestInit,
  networkText: string = pageText("requestNetwork"),
) {
  try {
    const response = await fetch(input, init);
    return {
      ok: response.ok,
      redirected: response.redirected,
      contentType: header(response, "content-type"),
      requestId: header(response, "X-Request-Id"),
      text: await response.text(),
    };
  } catch {
    throw new RequestFailed(networkText);
  }
}

// The reason a failed answer gives: the server's own `error`, otherwise `fallback` (the page's generic text
// unless given) followed by the first characters of the request id when the answer carried one.
export function resultError(
  { text, requestId }: { text: string; requestId?: string },
  fallback: string = pageText("requestFailed"),
) {
  const generic = requestId
    ? `${fallback} [${requestId.slice(0, 8)}]`
    : fallback;
  return serverError(parseBody(text), generic);
}

interface JsonOptions {
  fallback?: string;
  networkText?: string;
  requireBody?: boolean;
}

// Sends the request and returns its parsed JSON body (null for an empty or non-JSON body). A failed answer,
// or an OK one with no JSON body when `requireBody` is set, throws a RequestFailed with the reason to show.
export function requestJson<Body = unknown>(
  input: RequestInfo | URL,
  init: RequestInit | undefined,
  options: JsonOptions & { requireBody: true },
): Promise<Body>;
export function requestJson<Body = unknown>(
  input: RequestInfo | URL,
  init?: RequestInit,
  options?: JsonOptions,
): Promise<Body | null>;
export async function requestJson<Body = unknown>(
  input: RequestInfo | URL,
  init?: RequestInit,
  { fallback, networkText, requireBody = false }: JsonOptions = {},
): Promise<Body | null> {
  const result = await requestResult(input, init, networkText);
  const body = parseBody<Body>(result.text);
  if (result.ok && !(requireBody && body === null)) return body;
  throw new RequestFailed(resultError(result, fallback));
}

// Sends the request and returns the answer's text. A failed answer throws a RequestFailed with the reason to show,
// and so does a redirected one: a redirect followed to the sign-in page or another page is not the text asked for.
export async function requestText(
  input: RequestInfo | URL,
  init?: RequestInit,
  options: { fallback?: string; networkText?: string } = {},
) {
  const result = await requestResult(input, init, options.networkText);
  if (result.redirected) throw new RequestFailed(pageText("requestRedirected"));
  if (!result.ok)
    throw new RequestFailed(resultError(result, options.fallback));
  return result.text;
}

// The text to show for any error caught by a caller of the helpers above: its own message when it is a
// RequestFailed, otherwise `fallback` (the page's generic text unless given).
export function failureText(
  error: unknown,
  fallback: string = pageText("requestFailed"),
) {
  return error instanceof RequestFailed ? error.message : fallback;
}

// Shows `message` as an error toast.
export function showFailure(message: string) {
  showToast(message, { type: "error" });
}

// Shows the failure as an error toast. An error that is not a RequestFailed (a bug in the page's own code)
// is also logged, since its message is not shown.
export function reportFailure(error: unknown) {
  if (!(error instanceof RequestFailed)) console.error(error);
  showFailure(failureText(error));
}
