import { escapeHtml, inviteDetail, renderInvitePage } from './invite-page.js';

const ID = '0b6f3c1e-8a2d-4c5e-9f10-2a3b4c5d6e7f';
const URL = `https://tikum.example:10000/s/${ID}`;

describe('invite page', () => {
  it('writes the start in Asia/Jakarta, then the venue', () => {
    // 05:00 UTC is 12:00 WIB.
    expect(inviteDetail(new Date('2026-12-12T05:00:00Z'), 'hachi grill')).toBe(
      'Sat 12 Dec, 12:00 · hachi grill',
    );
    // "Sep" as in the app, not the "Sept" of en-GB.
    expect(inviteDetail(new Date('2026-09-11T17:05:00Z'), 'hachi grill')).toBe(
      'Sat 12 Sep, 00:05 · hachi grill',
    );
  });

  it('escapes the session text in tags and body', () => {
    expect(escapeHtml(`<a href="x">Tom & Jerry's</a>`)).toBe(
      '&lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&#39;s&lt;/a&gt;',
    );
    const html = renderInvitePage(ID, URL, {
      name: '"><script>alert(1)</script>',
      detail: 'Sat 12 Dec, 12:00',
      imageUrl: 'https://cdn.example/c.jpg',
    });
    expect(html).not.toContain('<script>');
    expect(html).toContain(
      '<meta property="og:title" content="&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;">',
    );
  });

  it('gives a preview the title, detail, image and link', () => {
    const html = renderInvitePage(ID, URL, {
      name: 'Mamam bareng',
      detail: 'Sat 12 Dec, 12:00 · hachi grill',
      imageUrl: 'https://cdn.example/c.jpg',
    });
    expect(html).toContain('<title>Mamam bareng · Tikum</title>');
    expect(html).toContain(
      '<meta property="og:image" content="https://cdn.example/c.jpg">',
    );
    expect(html).toContain(`<meta property="og:url" content="${URL}">`);
    expect(html).toContain('<h1>Mamam bareng</h1>');
    expect(html).toContain(
      `intent://app/s/${ID}#Intent;scheme=tikum;package=com.tikum.tikum;end`,
    );
  });
});
