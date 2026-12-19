import { requireUser } from "@/lib/api";
import { PortalHeading } from "@/components/localized-text";
import { ProfileSettings } from "@/components/profile-settings";

export default async function ProfilePage() {
  const user = await requireUser();
  return (
    <main className="portal-content">
      <PortalHeading
        eyebrowId={user.role === "admin" ? "Administrasi" : "Ruang Riset"}
        eyebrowEn={user.role === "admin" ? "Administration" : "Workspace"}
        titleId="Pengaturan Akun"
        titleEn="Account Settings"
      />
      <ProfileSettings user={user} />
    </main>
  );
}
