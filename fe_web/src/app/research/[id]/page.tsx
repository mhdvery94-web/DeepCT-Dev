import Link from "next/link";
import { notFound } from "next/navigation";
import { ApiError, apiRequest } from "@/lib/api";
import { LanguageToggle } from "@/lib/i18n";
import type { ApiEnvelope, NewsPost } from "@/lib/types";
import { LocalizedDate, Tr } from "@/components/localized-text";
import { NewsShowcase } from "@/components/news-showcase";

export default async function ResearchArticle({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^\d+$/.test(id)) notFound();
  let post: NewsPost;
  try {
    const response = await apiRequest<ApiEnvelope<NewsPost>>(`/news/${id}`, {
      next: { revalidate: 60, tags: ["research-news"] },
    });
    post = response.data;
  } catch (error) { if (error instanceof ApiError && error.status === 404) notFound(); throw error; }
  return (
    <main className="research-article">
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 16, marginBottom: 24 }}>
        <Link className="text-link" href="/#research" style={{ marginBottom: 0 }}>
          ← <Tr id="Kembali ke berita riset" en="Back to research news" />
        </Link>
        <LanguageToggle />
      </div>
      <article>
        <span className="eyebrow"><Tr id="Berita Riset" en="Research News" /></span>
        <h1>{post.title}</h1>
        {post.published_at && <LocalizedDate value={post.published_at} />}
        <p className="research-article__summary">{post.summary}</p>
        {(post.has_image || post.has_video) && <div className="research-article__media"><NewsShowcase posts={[post]} /></div>}
        <div className="research-article__body">
          {(post.body?.trim() || post.summary).split(/\n\s*\n/).map((paragraph, index) => <p key={index}>{paragraph}</p>)}
        </div>
      </article>
    </main>
  );
}
