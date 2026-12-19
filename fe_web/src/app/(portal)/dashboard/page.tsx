import { DashboardContent } from "@/components/dashboard-content";
import { getUserStats, requireUser } from "@/lib/api";

export default async function DashboardPage() {
  const user = await requireUser();
  const stats = await getUserStats(user.role);
  return <DashboardContent user={user} stats={stats} />;
}
