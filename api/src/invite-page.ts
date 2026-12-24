/**
 * The invite link page `GET /s/{id}` (app.controller.ts): an "Open in Tikum"
 * button, and the session's name, time, place and cover for the preview
 * chat apps draw from its Open Graph tags (docs/frontend/architecture.md §
 * Invite links and deep links). The profile link page `GET /u/{id}` has only
 * the button.
 */

/** The app's Android package (app/android/app/build.gradle.kts). */
const ANDROID_PACKAGE = 'com.tikum.tikum';

/** The category photos in `assets/categories`, a session's cover when it has none. */
export const CATEGORY_IMAGES = [
  'automotive.jpg',
  'creative_learning.jpg',
  'entertainment.jpg',
  'food_drinks.jpg',
  'games.jpg',
  'others.jpg',
  'sports.jpg',
] as const;

/** What the page and the link preview show of a session. */
export interface InvitePreview {
  name: string;
  /** "Sat 12 Dec, 12:00 · hachi grill", as the app's share text. */
  detail: string;
  /** Absolute URL of the cover photo, or of the category photo. */
  imageUrl: string;
}

const TIME_ZONE = 'Asia/Jakarta';
const DATE = new Intl.DateTimeFormat('en-GB', {
  timeZone: TIME_ZONE,
  weekday: 'short',
  day: 'numeric',
  month: 'short',
});
const TIME = new Intl.DateTimeFormat('en-GB', {
  timeZone: TIME_ZONE,
  hour: '2-digit',
  minute: '2-digit',
  hourCycle: 'h23',
});

/** "Sat 12 Dec, 12:00 · hachi grill" in Asia/Jakarta. */
export function inviteDetail(start: Date, place: string): string {
  return `${DATE.format(start)}, ${TIME.format(start)} · ${place}`;
}

/** The category photo of `slug`, one of `CATEGORY_IMAGES`. */
export function categoryImage(slug: string): string {
  return `${slug}.jpg`;
}

const ESCAPES: Record<string, string> = {
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#39;',
};

export function escapeHtml(text: string): string {
  return text.replace(/[&<>"']/g, (c) => ESCAPES[c]);
}

/**
 * The page of the session `id`, reached at `url`. Without `preview` (an
 * unknown id, a draft or a `friend_only` session) it names no session. Anyone who can see a session
 * shares the same link, so the copy doesn't say "invited".
 */
export function renderInvitePage(
  id: string,
  url: string,
  preview: InvitePreview | null,
): string {
  const title = preview ? escapeHtml(preview.name) : 'Tikum session';
  const detail = preview ? escapeHtml(preview.detail) : '';
  const image = preview ? escapeHtml(preview.imageUrl) : '';
  const tags = preview
    ? `<meta property="og:type" content="website">
<meta property="og:site_name" content="Tikum">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${detail}">
<meta property="og:image" content="${image}">
<meta property="og:url" content="${escapeHtml(url)}">
<meta name="twitter:card" content="summary_large_image">
`
    : '';
  const heading = preview
    ? `<img src="${image}" alt="">
<h1>${title}</h1>
<p>${detail}</p>`
    : '<h1>Someone shared a Tikum session with you</h1>';
  return renderPage({
    path: 's',
    id,
    title: preview ? `${title} · Tikum` : title,
    tags,
    heading,
    hint: 'Open it in the Tikum app to see the details and join.',
  });
}

/**
 * The page of a profile link, `GET /u/{id}`. It needs no sign-in, so it says
 * nothing about the person, not even whether they exist.
 */
export function renderProfilePage(id: string): string {
  return renderPage({
    path: 'u',
    id,
    title: 'Tikum profile',
    tags: '',
    heading: '<h1>Someone shared a Tikum profile with you</h1>',
    hint: 'Open it in the Tikum app to see the profile.',
  });
}

/** An "Open in Tikum" page for `tikum://app/{path}/{id}`; the other fields are HTML. */
function renderPage(page: {
  path: 's' | 'u';
  id: string;
  title: string;
  tags: string;
  heading: string;
  hint: string;
}): string {
  // Encoded although the route already validated a UUID: CodeQL can't see
  // that validation and reports reflected XSS without it.
  const open = `intent://app/${page.path}/${encodeURIComponent(page.id)}#Intent;scheme=tikum;package=${ANDROID_PACKAGE};end`;
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${page.title}</title>
${page.tags}<style>
body{font-family:system-ui,sans-serif;max-width:28rem;margin:4rem auto;padding:0 1.5rem;text-align:center;color:#1a1a1a}
img{width:100%;aspect-ratio:1.91;object-fit:cover;border-radius:14px}
a{display:inline-block;margin-top:1.5rem;padding:.9rem 1.6rem;border-radius:999px;background:#1a1a1a;color:#fff;text-decoration:none;font-weight:600}
</style>
</head>
<body>
${page.heading}
<p>${page.hint}</p>
<a href="${open}">Open in Tikum</a>
</body>
</html>`;
}
