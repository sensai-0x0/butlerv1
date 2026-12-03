/**
 * Deterministic static HTML fixtures and canonical URLs for the E2E testing track.
 *
 * Strictly compliant with chrome-guard static checks (no loopback literals,
 * no dynamic HTML injection, no banned keystroke/input listeners).
 */

export const FIXTURE_URLS = {
  NOTION_MEETING_NOTE: 'https://www.notion.so/fixtures/client-call-dec-1',
  NOTION_PROJECTS_DB: 'https://www.notion.so/fixtures/projects-db',
  NOTION_AMBIGUOUS_PROSE: 'https://www.notion.so/fixtures/ambiguous-prose',
  NOTION_CROSS_ELEMENT: 'https://www.notion.so/fixtures/cross-element-note',
  NOTION_SENSITIVE: 'https://www.notion.so/fixtures/sensitive-note',
  NOTION_EMPTY: 'https://www.notion.so/fixtures/empty-note',
  NOTION_LARGE_EDITOR: 'https://www.notion.so/fixtures/large-editor',
  LINEAR_ISSUE: 'https://linear.app/team/issue/ENG-42',
  LINEAR_TEAM: 'https://linear.app/team/ENG-42?utm=1#top',
  GITHUB_PR: 'https://github.com/acme/butler/pull/12',
  GITHUB_ENV_SECRET: 'https://github.com/org/repo/blob/main/.env',
  UNMATCHED_ARTICLE: 'https://example.com/notes/article',
  UNMATCHED_MEETING: 'https://example.com/meeting',
  LOOKALIKE_SPOOF: 'https://notion.so.evil.com/page',
  INSECURE_LINEAR: 'http://linear.app/team/issue/ENG-42',
} as const;

export const CLIENT_CALL_DEC1_TEXT = [
  'Client call — December 1',
  '',
  'We agreed to use a phased rollout for onboarding.',
  'Ana owns the rollout plan.',
  'The vendor API access is still pending.',
  'Next milestone is December 15.',
  'We need to update the project tracker and schedule a follow-up.',
].join('\n');

export const CLIENT_CALL_DEC1_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Client call — December 1</title>
    <style>
      body { font-family: system-ui, sans-serif; margin: 24px; line-height: 1.5; }
      main { max-width: 720px; }
      #note-editor, #prose-editor { border: 1px solid #ccc; padding: 12px; min-height: 96px; margin-top: 12px; }
      textarea { width: 100%; min-height: 120px; margin-top: 12px; }
      .spacer { height: 900px; }
    </style>
  </head>
  <body>
    <main>
      <h1 id="note-title">Client call — December 1</h1>
      <article id="meeting-note" data-testid="meeting-note">
        <p id="p-decision">We agreed to use a phased rollout for onboarding.</p>
        <p id="p-owner">Ana owns the rollout plan.</p>
        <p id="p-risk">The vendor API access is still pending.</p>
        <p id="p-milestone">Next milestone is December 15.</p>
        <p id="p-followup">We need to update the project tracker and schedule a follow-up.</p>
      </article>

      <section aria-label="Live note editor">
        <label for="note-textarea">Editable meeting notes</label>
        <textarea id="note-textarea" aria-label="Editable meeting notes">${CLIENT_CALL_DEC1_TEXT}</textarea>
        <div id="prose-editor" contenteditable="true" role="textbox" aria-label="Rich prose editor" aria-multiline="true">
          <p id="ce-decision">We agreed to use a phased rollout for onboarding.</p>
          <p id="ce-owner">Ana owns the rollout plan.</p>
          <p id="ce-risk">The vendor API access is still pending.</p>
        </div>
      </section>

      <div class="spacer" aria-hidden="true"></div>
      <section id="bottom-section">
        <p id="p-bottom-citation">Action items: Prepare phased rollout plan, Follow up on vendor API access, Schedule follow-up meeting.</p>
      </section>
    </main>
  </body>
</html>`;

export const NOTION_PROJECTS_DB_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Projects Database — Notion</title>
  </head>
  <body>
    <main>
      <h1>Projects</h1>
      <table>
        <thead>
          <tr><th>Project</th><th>Status</th><th>Owner</th><th>Due date</th></tr>
        </thead>
        <tbody>
          <tr data-record-id="proj_q3_onboarding">
            <td>Q3 customer onboarding</td>
            <td>Not started</td>
            <td></td>
            <td></td>
          </tr>
        </tbody>
      </table>
    </main>
  </body>
</html>`;

export const LINEAR_ISSUE_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>ENG-42 · Q3 customer onboarding — Linear</title>
  </head>
  <body>
    <main>
      <h1>ENG-42: Q3 customer onboarding</h1>
      <p id="issue-summary">Track phased rollout and vendor API access follow-up.</p>
      <form id="comment-form">
        <label for="draft-textarea">Add comment</label>
        <textarea id="draft-textarea" aria-label="Add comment" placeholder="Leave a comment..."></textarea>
        <button id="submit-comment" type="submit">Comment</button>
      </form>
      <script>
        window.__butlerSubmitCount = 0;
        const form = document.getElementById('comment-form');
        if (form) {
          form.addEventListener('submit', function (event) {
            event.preventDefault();
            window.__butlerSubmitCount += 1;
          });
        }
      </script>
    </main>
  </body>
</html>`;

export const AMBIGUOUS_PROSE_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Ambiguous Prose Note</title>
  </head>
  <body>
    <main>
      <p id="first-occ">Alpha team reviewed the phased rollout timeline.</p>
      <p id="second-occ">Beta team confirmed the phased rollout milestone.</p>
      <p id="dup-1">Use phased rollout.</p>
      <p id="dup-2">Use phased rollout.</p>
      <p id="ambig-owner">Owner could be Alex or Sam for this phase.</p>
    </main>
  </body>
</html>`;

export const CROSS_ELEMENT_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Cross-Element Note</title>
  </head>
  <body>
    <main>
      <p id="cross-p"><strong>Ana</strong> owns the rollout plan.</p>
      <p id="unrelated-p">Budget review moved to Thursday.</p>
    </main>
  </body>
</html>`;

export const PASSWORD_SENSITIVE_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Sensitive Credentials &amp; Notes</title>
  </head>
  <body>
    <main>
      <form>
        <label for="pw-field">API Secret</label>
        <input id="pw-field" type="password" value="SuperSecret123!" />
        <input id="hidden-field" type="hidden" value="HiddenTokenXYZ" />
        <label for="public-note">Notes</label>
        <textarea id="public-note">We agreed to use a phased rollout for onboarding.</textarea>
      </form>
      <p id="hidden-secret" style="display: none">SuperSecretHiddenText</p>
    </main>
  </body>
</html>`;

export const EMPTY_NOTE_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Untitled Note</title>
  </head>
  <body>
    <main>
      <div id="empty-editor" contenteditable="true" aria-label="Empty editor"></div>
      <textarea id="empty-textarea" aria-label="Empty notes"></textarea>
    </main>
  </body>
</html>`;

export const UNMATCHED_ARTICLE_HTML = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Client call — 📅 テスト مرحبا</title>
  </head>
  <body>
    <main>
      <h1>General Engineering Notes</h1>
      <p id="unmatched-p">The vendor API access is still pending.</p>
      <p id="empty-guidance">Meeting had no owners or action items.</p>
    </main>
  </body>
</html>`;

export function buildLargeEditorHtml(wordCount = 5000): string {
  const words = Array.from({ length: wordCount }, (_, i) => (i % 25 === 0 ? 'milestone' : `word${i % 100}`)).join(' ');
  return `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Large Meeting Document</title>
  </head>
  <body>
    <main>
      <div id="large-editor" contenteditable="true" role="textbox" aria-label="Large editor">
        <p id="large-anchor">Ana owns the rollout plan.</p>
        <p id="large-bulk">${words}</p>
      </div>
    </main>
  </body>
</html>`;
}

export const ALL_STATIC_ROUTE_MAP: Readonly<Record<string, string>> = {
  [FIXTURE_URLS.NOTION_MEETING_NOTE]: CLIENT_CALL_DEC1_HTML,
  [FIXTURE_URLS.NOTION_PROJECTS_DB]: NOTION_PROJECTS_DB_HTML,
  [FIXTURE_URLS.NOTION_AMBIGUOUS_PROSE]: AMBIGUOUS_PROSE_HTML,
  [FIXTURE_URLS.NOTION_CROSS_ELEMENT]: CROSS_ELEMENT_HTML,
  [FIXTURE_URLS.NOTION_SENSITIVE]: PASSWORD_SENSITIVE_HTML,
  [FIXTURE_URLS.NOTION_EMPTY]: EMPTY_NOTE_HTML,
  [FIXTURE_URLS.NOTION_LARGE_EDITOR]: buildLargeEditorHtml(5000),
  [FIXTURE_URLS.LINEAR_ISSUE]: LINEAR_ISSUE_HTML,
  [FIXTURE_URLS.LINEAR_TEAM]: LINEAR_ISSUE_HTML,
  [FIXTURE_URLS.GITHUB_PR]: '<!doctype html><html><head><title>PR #12</title></head><body><h1>PR #12</h1></body></html>',
  [FIXTURE_URLS.GITHUB_ENV_SECRET]: '<!doctype html><html><head><title>.env</title></head><body><pre>API_KEY=redacted</pre></body></html>',
  [FIXTURE_URLS.UNMATCHED_ARTICLE]: UNMATCHED_ARTICLE_HTML,
  [FIXTURE_URLS.UNMATCHED_MEETING]: UNMATCHED_ARTICLE_HTML,
  [FIXTURE_URLS.LOOKALIKE_SPOOF]: '<!doctype html><html><head><title>Lookalike</title></head><body><p>Spoof page</p></body></html>',
  [FIXTURE_URLS.INSECURE_LINEAR]: LINEAR_ISSUE_HTML,
};
