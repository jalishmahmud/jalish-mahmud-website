# Blog authoring and image roles

The existing Next.js/MongoDB/Tiptap blog remains in place. No image-hosting migration or category dashboard was introduced.

## Data layer

Mongoose connects to the existing MongoDB database through `lib/db/mongoose.js`. The `models/` directory defines the `blogs`, `categories`, and `admins` collections; `lib/repositories/` owns their queries. Existing documents and collection names remain unchanged, including legacy blog image and slug fields. Zod still validates article input at the API boundary.

Public lists use a projected aggregation that omits stored Base64 images and article HTML, with a 60-second cache invalidated after admin edits. Article pages read the body but replace stored cover/social images with URL markers; the admin editor still reads the full document. Mongoose `lean()` keeps read-only results as plain objects. Views use an atomic increment. Schema indexes match the existing blog/category indexes and are created explicitly on writes rather than on every server startup.

## Images

| Field | Recommended dimensions | Use |
| --- | --- | --- |
| `coverImage` | 1200 × 630 | Article detail, normal/category/homepage/related cards; article schema; social fallback |
| `featuredImage` | 1250 × 1320 | Only the special featured section on `/blog` |
| `socialImage` | 1200 × 630 | Open Graph and Twitter/X; article schema fallback when no real cover exists |

JPG, PNG or WebP, maximum **1,500,000 bytes** per uploaded image. Dimensions are recommendations, not publishing restrictions. Browser preview shows dimensions, size and format for new uploads, plus an aspect-ratio warning. Server validates Base64 size and image signatures. Replace or Remove explicitly; edits without a new upload preserve existing images. Unchecking Featured retains the stored featured image but stops exposing it publicly.

Featured fallback: `featuredImage → coverImage`. Social fallback: `socialImage → coverImage → /api/og/default`. Article schema prefers a real cover, then a real social image, and omits the image property if neither exists; the generic branded placeholder remains available for sharing. The featured image never becomes an automatic social or article-detail image. A missing cover uses the branded default placeholder; it does not use the featured image. Article/featured images render with natural height and contain behavior to show the complete image. Related cards use cover images and separate title/category links.

Cover alt text remains the compatible `imageAlt` field. `featuredImageAlt` falls back to cover alt, then the existing title-based fallback. Provide real descriptions of images rather than keyword lists.

MongoDB stores Base64 as before. Public objects replace stored images with HTTPS endpoint URLs. `/api/blog-images/[id]/cover`, `/featured`, `/social` serve published images. `/og` remains a supported legacy alias for social images. Raw Base64 and data URIs are supported; MIME must match an allowed image signature. Metadata never receives data URIs. Legacy `image`, `seo.ogImage` and `seo.socialImage` remain readable; `socialImage` is the canonical new field. Empty strings represent explicit removal and take precedence over legacy aliases. Existing routes remain valid.

Three 1.5 MB images expand to about 6 MB of Base64 JSON. Ensure nginx permits around **8m** request bodies for the authenticated `/api/blogs` and `/api/blogs/` locations; the contact endpoint should retain its separate 64k limit. Existing data is not rewritten in bulk. Unknown HTTPS image URLs remain unoptimized unless explicitly allowed by the existing ContentImage component.

## Categories

The admin dropdown loads saved records plus unique categories derived from existing blogs (draft or published). No fixed category list. Add New Category expands a keyboard-accessible inline fieldset with name, auto-generated editable slug, Cancel and Add actions. Existing names are reused case-insensitively; duplicate slugs select the existing category. Saved categories persist even before they have an article.

New MongoDB `categories` documents contain `_id`, `name`, normalized `nameKey`, `slug`, `createdAt`, `updatedAt`. Unique indexes on `nameKey` and `slug` are created on first category save. Atomic upsert plus duplicate-key retry handles concurrent creation. Ensure the database account can create indexes. Blog storage keeps compatible `category` text and `categorySlug`, with a `categoryId` string for saved records. Public routes still use categorySlug, not a join or ObjectId.

Existing string/object categories are read without a bulk migration. Their saved slugs are preserved when discovered. Selecting/saving an old category registers it in the collection as needed; old articles do not need recreation. Existing legacy case variants with already-distinct custom slugs are not destructively rewritten. Category delete/edit management is not included.

Public categories still derive from published blogs, so empty saved categories and draft-only categories do not appear publicly or in the sitemap. Homepage receives lightweight card fields for up to three posts per published category, retaining every category tab while showing only three articles at once. All is first/default; filters use category slugs and preserve crawlable article/category links. Related posts remain published-only, same-category, exclude the current post and are limited to three.

## Editor and SEO

The editor keeps Tiptap, tags, feature toggle and publication flow, grouped into Main content, Organization, Images, SEO and Publication. SEO title/description counters (60/160) are guidance; existing 180/320 safety limits remain. No meta keywords UI/tag was introduced.

- SEO title → blog title.
- Meta description → excerpt.
- Social title → SEO title → blog title.
- Social description → meta description → excerpt.
- Social image → cover → branded default.

Search/social previews update with title, description, category, slug and image changes. They are illustrative, not guaranteed platform renderings. Canonical, OG URL, author, dates and schemas remain automatic. Editing a saved article title does not regenerate its slug. Manual changes to a published slug preserve its old URL as a permanent redirect to the current category/slug; successive changes redirect directly to the latest URL. Only the current URL appears in the sitemap. Drafts remain unavailable through both current and historical URLs, including when a previously published article is unpublished.

The server owns `publishedSlugs` (published slug history) and `urlSlugs` (current slug plus published history). The first save of a legacy article preserves its existing slug if it is published or has a stored publication date. Client-supplied history is ignored. New draft-only slugs do not become public aliases. A sparse unique index on `urlSlugs` is created on the first authenticated save, so the database account needs index-creation permission. No bulk migration is performed; already-lost historical slugs cannot be recovered automatically. Creation adds a numeric suffix when either a current slug or an alias is taken; editing into another article's current slug or alias returns 409. Concurrent URL claims are protected by the database index, and simultaneous saves of one article may return 409 to avoid losing a published URL. Preview displays the last saved content; save draft before previewing unsaved changes.

## Verification

```sh
npm test
npm run lint
NEXT_PUBLIC_SITE_URL=https://your-production-domain.example npm run build
```

`scripts/check-blog-integration.mjs` is an **isolated local integration test**, not a production migration. It connects only to loopback, clears the fixed `portfolio_contact_blog_test` database, creates a test admin and fixtures, and tests authenticated save/edit, category concurrency/persistence, legacy compatibility, image endpoints/schema fallbacks, view tracking, the admin dashboard, unfeaturing, homepage categories, drafts and sitemap. It also checks published slug redirects, alias collisions, concurrent URL claims, same-article edits, unpublish/republish behavior and canonical-only sitemap entries. Start a dedicated temporary MongoDB on port 27029 and a fresh app process on port 3100 using that test database; never run it against a real database with that name. The script leaves fixtures for browser checks. Stop/remove the temporary database after testing.

Browser acceptance: upload distinct cover/portrait/social images, mark Featured, save and verify /blog vs detail vs OG; remove featured/social and verify fallbacks; unfeature/re-enable and verify preservation; create a category then load a new editor; verify case variants reuse it; filter homepage across more than three posts; resize 320/375/768/1024/1440; verify full images, alt text and mobile editor/previews. Check social sharing after deployment against real publicly accessible images.

## Implementation verification (2026-09-27)

Three image/merge validation tests and the isolated MongoDB/API integration check passed. Chrome verified category persistence, image uploads, saved slug stability, homepage filters, and complete featured/detail images at 375/768/1440 widths without page errors. Lint and production build passed; this is a JavaScript project with no separate TypeScript check configured. Existing Edge Runtime deprecation warnings remain in the default OG generator. Production SEO smoke tests passed on 11 fallback-data public pages, including contact.

## SEO field audit (2026-10-01)

Existing article title, slug, excerpt, body, category, tags, cover/featured/social images and SEO/social overrides are saved and used. Title supplies the visible H1 and BlogPosting headline; SEO title supplies browser/search title with the site-name suffix. Excerpt is visible and the description fallback. Category supplies URLs/breadcrumbs/related articles; tags supply article metadata and structured-data keywords, not Google meta-keyword ranking signals. Author identity, canonical URLs, first-publication/modification timestamps, breadcrumbs and sitemap entries are automatic for published articles.

Added optional `socialImageAlt` (250 characters) to describe a custom social image in Open Graph and Twitter/X metadata. Cover fallback uses `imageAlt`; legacy posts without the new field use title-based fallback text. Social image alt is also shown in the editor preview. For images inside the body, the Image upload prompts for alt text; select an existing image and choose **Image alt text** to edit it. Empty alt is suitable for decorative images. Enabled Tiptap Base64 parsing so existing embedded uploads survive reopening the editor.

Public blog-image and default OG endpoints now override the general API noindex header; authenticated JSON APIs remain noindex and draft images remain unavailable. The visible author link now targets the homepage rather than the removed About anchor.

For each article, write a unique, useful title, short readable slug, clear excerpt, substantial original content with H2/H3 headings, relevant internal links, category, and a representative cover with descriptive alt text. SEO title/description and social overrides are optional because fallbacks exist. Length counters are writing guidance, not Google character limits. No manual canonical, author, date, focus-keyword or meta-keyword field is needed for this single-author workflow. More fields do not guarantee rankings; Google may choose different title/snippet text. The editor keeps body images embedded in MongoDB for compatibility, but public article pages and authenticated previews rewrite them to content-addressed same-origin image URLs. This keeps image bytes out of client-side navigation payloads and works for existing posts without a data migration. Public image requests are served only for published articles; draft previews require the admin session. Public cover/social URLs remain the separately crawlable article images.

References: [Google Article structured data](https://developers.google.com/search/docs/appearance/structured-data/article), [Google snippets](https://developers.google.com/search/docs/appearance/snippet), [Tiptap image configuration](https://tiptap.dev/docs/editor/extensions/nodes/image).

Audit verification: lint and production build passed; three blog unit tests passed; isolated local MongoDB integration verified custom search/social overrides, canonical/H1 separation, social-alt persistence and fallback, indexable image headers, legacy compatibility and draft exclusion. Production SEO smoke checks passed on 11 fallback pages. Existing Edge Runtime deprecation warnings remain. No production database records were changed.

## Whole-site audit follow-up (2026-10-03)

Five blog unit tests and the expanded isolated MongoDB/API integration passed, including published URL history, collision/concurrent-save handling, draft exclusion, canonical-only sitemaps, cover-first Article schema and omission of the generic logo when an article has no image. Public image infrastructure failures now return 503/no-store rather than 404. Lint and the production build pass; the earlier default-OG Edge Runtime warning has been resolved. See [the full review](SEO-REVIEW-2026-10-03.md) for live versus local evidence and remaining editorial/performance work.
