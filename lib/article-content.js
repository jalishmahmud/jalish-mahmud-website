import { createHash } from "node:crypto";
import sanitizeHtml from "sanitize-html";

function tableCell(tagName, attributes) {
  const align = /\btext-align\s*:\s*(left|center|right)\b/i.exec(attributes.style || "")?.[1]?.toLowerCase()
    || attributes.align?.toLowerCase();
  return { tagName, attribs: { ...attributes, ...(align && ["left", "center", "right"].includes(align) ? { align } : {}) } };
}

export function sanitizeContent(html) {
  const cleaned = sanitizeHtml(html || "", {
    allowedTags: [...sanitizeHtml.defaults.allowedTags, "img"],
    allowedAttributes: {
      ...sanitizeHtml.defaults.allowedAttributes,
      a: ["href", "target", "rel"],
      img: ["src", "alt", "title"],
      span: ["class"],
      code: ["class"],
      pre: ["class"],
      th: ["colspan", "rowspan", "align"],
      td: ["colspan", "rowspan", "align"],
    },
    allowedClasses: { span: ["hljs-*"], code: ["language-*"], pre: ["language-*"] },
    transformTags: {
      a: sanitizeHtml.simpleTransform("a", { rel: "noopener noreferrer" }),
      th: tableCell,
      td: tableCell,
    },
    allowedSchemes: ["http", "https", "data"],
    exclusiveFilter: (frame) => frame.tag === "div" ? "excludeTag" : false,
  });
  // Pasted editors often place a <br> between block elements. The blocks
  // already create the separation; keep breaks inside nonempty paragraphs.
  return cleaned
    .replace(/<p>(?:(?:\s|&nbsp;|&#160;|<br\s*\/?>(?:\s|&nbsp;)*)|<\/?(?:span|strong|em|b|i|u)(?:\s[^>]*)?>)*<\/p>/gi, "")
    .replace(/(<\/(?:p|div|section|article|blockquote|ul|ol|h[1-6]|pre|table)>)(?:\s*<br\s*\/?>(?:\s|&nbsp;)*)+(?=<(?:p|div|section|article|blockquote|ul|ol|h[1-6]|pre|table)\b)/gi, "$1");
}

function inlineImageSource(tag) {
  const match = /\bsrc="([^"]*)"/i.exec(tag);
  return match && /^data:image\/(?:jpeg|jpg|png|webp);base64,/i.test(match[1])
    ? match[1]
    : null;
}

function inlineImageKey(source) {
  return createHash("sha256").update(source).digest("hex");
}

export function rewriteInlineContentImages(html, blogId) {
  if (!blogId) return html;
  return html.replace(/<img\b[^>]*>/gi, (tag) => {
    const source = inlineImageSource(tag);
    if (!source) return tag;
    const key = inlineImageKey(source);
    const url = `/api/blog-images/${encodeURIComponent(blogId)}/content/${key}`;
    return tag.replace(/\bsrc="[^"]*"/i, `src="${url}"`);
  });
}

export function findInlineContentImage(html, key) {
  if (!/^[a-f0-9]{64}$/i.test(key)) return null;
  let source = null;
  html.replace(/<img\b[^>]*>/gi, (tag) => {
    const candidate = inlineImageSource(tag);
    if (candidate && inlineImageKey(candidate) === key.toLowerCase()) {
      source = candidate;
      return "";
    }
    return tag;
  });
  return source;
}
