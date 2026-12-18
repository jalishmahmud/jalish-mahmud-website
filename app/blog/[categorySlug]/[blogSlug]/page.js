import ContentImage from "@/components/ContentImage/ContentImage";
import Link from "next/link";
import { notFound, permanentRedirect } from "next/navigation";
import Header from "@/components/Header/Header";
import Footer from "@/components/Footer/Footer";
import BlogShare from "@/components/BlogShare/BlogShare";
import CodeCopyButtons from "@/components/CodeCopyButtons/CodeCopyButtons";
import BlogViewTracker from "@/components/BlogViewTracker/BlogViewTracker";
import BlogSidebar from "@/components/BlogSidebar/BlogSidebar";
import { getBlogBySlug, getPublishedBlogs, sanitizeContent } from "@/lib/blog";
import { rewriteInlineContentImages } from "@/lib/article-content";
import { getBlogUrl, getCategoryUrl } from "@/lib/blog-urls";
import { cleanText, siteUrl } from "@/lib/utils";
import { buildPageMetadata, isoDate, serializeJsonLd, breadcrumbData, authorData } from "@/lib/seo";
import { siteConfig } from "@/lib/site-config";
import baseStyles from "../../[slug]/page.module.css";
import articleStyles from "@/styles/article-content.module.css";
import { withDesignStyles } from "@/lib/design-styles";
const styles = withDesignStyles(baseStyles, "blog-post");

export const dynamic = "force-dynamic";

async function resolvePost(params) {
  const { categorySlug, blogSlug } = await params;
  const post = await getBlogBySlug(blogSlug.toLowerCase());
  if (!post) notFound();
  if (categorySlug !== post.categorySlug || blogSlug !== post.slug) permanentRedirect(getBlogUrl(post));
  return post;
}

export async function generateMetadata({ params }) {
  const post = await resolvePost(params);
  const publishedTime = isoDate(post.publishedAt || post.date);
  return buildPageMetadata({
    title: post.seo?.title?.trim() || post.title,
    description: post.seo?.description?.trim() || post.excerpt,
    path: getBlogUrl(post),
    ogTitle: post.seo?.ogTitle?.trim() || post.seo?.title?.trim() || post.title,
    ogDescription: post.seo?.ogDescription?.trim() || post.seo?.description?.trim() || post.excerpt,
    image: post.socialImage || post.coverImage,
    imageAlt: (post.socialImage ? post.socialImageAlt : post.imageAlt) || `Image for ${post.title}`,
    article: { publishedTime, modifiedTime: isoDate(post.updatedAt) || publishedTime, authors: [siteUrl("/")], section: post.category, tags: post.tags },
  });
}

export default async function BlogPost({ params }) {
  const post = await resolvePost(params);
  const published = await getPublishedBlogs();
  const related = published.filter((item) => item.slug !== post.slug && item.categorySlug === post.categorySlug).slice(0, 3);
  const blogUrl = siteUrl(getBlogUrl(post));
  // Article schema should identify a representative article image, not the
  // site's generic sharing logo. Keep the default image for OG/Twitter only.
  const articleImage = [post.coverImage, post.socialImage].find((image) => image && image !== siteUrl("/api/og/default"));
  const publishedTime = isoDate(post.publishedAt || post.date);
  const modifiedTime = isoDate(post.updatedAt) || publishedTime;
  const structuredData = { "@context": "https://schema.org", "@type": "BlogPosting", headline: post.title, description: cleanText(post.seo?.description?.trim() || post.excerpt), ...(articleImage ? { image: [articleImage] } : {}), author: authorData(), datePublished: publishedTime, dateModified: modifiedTime, keywords: post.tags, articleSection: post.category, mainEntityOfPage: { "@type": "WebPage", "@id": blogUrl } };
  const breadcrumbs = breadcrumbData([{ name: "Blog", path: "/blog" }, { name: post.category, path: getCategoryUrl(post.categorySlug) }, { name: post.title, path: getBlogUrl(post) }]);
  const articleContent = post.contentHtml || (Array.isArray(post.content) ? post.content.map((paragraph) => `<p>${paragraph}</p>`).join("") : post.content) || "";
  const articleHtml = rewriteInlineContentImages(sanitizeContent(articleContent), post._id);
  const hasCodeBlocks = /<pre(?:\s|>)/i.test(articleHtml);

  return <><Header /><main className="container"><script type="application/ld+json" dangerouslySetInnerHTML={{ __html: serializeJsonLd(structuredData) }} /><script type="application/ld+json" dangerouslySetInnerHTML={{ __html: serializeJsonLd(breadcrumbs) }} /><BlogViewTracker id={post._id} /><div className={styles.pageLayout}><BlogSidebar posts={published} activeCategorySlug={post.categorySlug} /><article className={styles.article}><nav aria-label="Breadcrumb" className={styles.breadcrumbs}><Link href="/">Home</Link><span>›</span><Link href="/blog">Blog</Link><span>›</span><Link prefetch={false} href={getCategoryUrl(post.categorySlug)}>{post.category}</Link><span>›</span><span aria-current="page">{post.title}</span></nav><div className={styles.meta}><Link prefetch={false} href={getCategoryUrl(post.categorySlug)}>{post.category}</Link><Link href="/" rel="author">{siteConfig.fullName}</Link><time dateTime={publishedTime}>{post.date} · {post.readTime}</time></div><h1>{post.title}</h1><ContentImage src={post.coverImage} alt={post.imageAlt || `Cover for ${post.title}`} loading="eager" fetchPriority="high" className={styles.image} sizes="(max-width: 900px) 100vw, 900px" /><p className={styles.excerpt}>{post.excerpt}</p><div className={`${styles.content} ${articleStyles.articleContent}`} data-code-copy-root dangerouslySetInnerHTML={{ __html: articleHtml }} />{hasCodeBlocks && <CodeCopyButtons slug={post.slug} />}<BlogShare title={post.title} url={blogUrl} />{related.length > 0 && <section className={styles.related}><h2>Related {post.category} Articles</h2><div className={styles.relatedGrid}>{related.map((item) => <article key={item.slug}><Link prefetch={false} href={getBlogUrl(item)}><ContentImage src={item.coverImage} alt={item.imageAlt || `Cover for ${item.title}`} sizes="(max-width: 700px) 100vw, 280px" /></Link><h3><Link prefetch={false} href={getBlogUrl(item)}>{item.title}</Link></h3><Link prefetch={false} href={getCategoryUrl(item.categorySlug)}>{item.category}</Link><span>{item.readTime}</span></article>)}</div></section>}</article></div></main><Footer /></>;
}
