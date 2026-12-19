import { requireAdmin } from "@/lib/api";
import { PortalHeading } from "@/components/localized-text";
import { StorageManagement } from "@/components/storage-management";

export default async function StoragePage() {
  await requireAdmin();
  return (
    <main className="portal-content">
      <PortalHeading
        eyebrowId="Administrasi"
        eyebrowEn="Administration"
        titleId="Manajemen Disk"
        titleEn="Disk Management"
      />
      <StorageManagement />
    </main>
  );
}
