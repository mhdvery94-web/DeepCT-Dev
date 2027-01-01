import { ModulePage } from "@/components/module-page";
import { requireUser } from "@/lib/api";
import { redirect } from "next/navigation";

export default async function PredictionsPage() {
  const user = await requireUser();
  if (user.role === "admin") redirect("/admin/queue");
  return <ModulePage eyebrow="Research workspace" title="Predictions" description={{ id: "Pilih model, pilih berkas, lalu jalankan prediksi.", en: "Choose a model, choose the files, then run the prediction." }} />;
}
