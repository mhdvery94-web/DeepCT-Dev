import { LandingContent } from "@/components/landing-content";
import { LandingExperience } from "@/components/landing-experience";
import { getPublishedNews } from "@/lib/api";
import "./bootslander.css";

export default async function Home() {
  const posts = await getPublishedNews();
  return (
    <LandingExperience>
      <LandingContent posts={posts} />
    </LandingExperience>
  );
}
