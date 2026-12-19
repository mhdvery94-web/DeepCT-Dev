import { ModulePage } from "@/components/module-page";
import { requireUser } from "@/lib/api";

export default async function MessagesPage() {
  const user = await requireUser();
  return (
    <ModulePage
      eyebrow={user.role === "admin" ? "Administration" : "Research workspace"}
      title={user.role === "admin" ? "Support inbox" : "Messages"}
      description="Keep your support and direct conversations in one place."
    />
  );
}
