import mongoose from "mongoose";
import { NextResponse } from "next/server";
import { requireAdmin } from "@/lib/auth";
import { findBlogContentById } from "@/lib/repositories/blog-repository";
import { decodeBlogImage } from "@/lib/image-data";
import { findInlineContentImage, sanitizeContent } from "@/lib/article-content";

function articleContent(blog) {
  return blog.contentHtml || (Array.isArray(blog.content)
    ? blog.content.map((paragraph) => `<p>${paragraph}</p>`).join("")
    : blog.content) || "";
}

function notFound() {
  return new NextResponse("Not found", {
    status: 404,
    headers: { "Cache-Control": "no-store" },
  });
}

export async function GET(_request, { params }) {
  const { id, imageKey } = await params;
  if (!mongoose.isObjectIdOrHexString(id) || !/^[a-f0-9]{64}$/i.test(imageKey)) return notFound();

  try {
    let blog = await findBlogContentById(id);
    const published = Boolean(blog);
    if (!blog) {
      try {
        await requireAdmin();
      } catch (error) {
        if (error.message === "UNAUTHORIZED") return notFound();
        throw error;
      }
      blog = await findBlogContentById(id, false);
    }
    if (!blog) return notFound();

    const html = sanitizeContent(articleContent(blog));
    const source = findInlineContentImage(html, imageKey);
    const image = decodeBlogImage(source);
    if (!image) return notFound();

    return new NextResponse(image.buffer, {
      status: 200,
      headers: {
        "Content-Type": image.mime,
        "Cache-Control": published
          ? "public, max-age=86400, s-maxage=86400, stale-while-revalidate=3600"
          : "private, no-store",
      },
    });
  } catch (error) {
    console.error("Unable to load inline blog image.", error);
    return new NextResponse("Image temporarily unavailable", {
      status: 503,
      headers: { "Cache-Control": "no-store", "Retry-After": "60" },
    });
  }
}
