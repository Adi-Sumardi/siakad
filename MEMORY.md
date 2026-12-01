# MEMORY: SIAKAD YAPI (Sistem Informasi Akademik)

## 📌 Ringkasan Proyek
- **Aplikasi**: SIAKAD YAPI (Akademik, Tagihan/SPP, Rekap Poin, Prestasi, Pengumuman, Portal Wali & Guru)
- **Arsitektur**:
  - Backend: Laravel 11 (PHP 8.4) Headless REST API
  - Frontend: Next.js 14 / Next.js 16 (App Router, Tailwind CSS, TypeScript)
  - Database: PostgreSQL 17 (Containerized Docker)
  - Reverse Proxy: Nginx Container (`127.0.0.1:8091`) di-proxy oleh Host Nginx dengan SSL Let's Encrypt

---

## 💳 Integrasi Multi-Bank Virtual Account (Bank Muamalat & BSI via e-SPP)
- **Webservice e-SPP Endpoint**: `http://43.225.66.150:8061`
- **Dual Bank Support**:
  - **Bank Muamalat (BMI)**: Kode Bank `147`, Kode Institusi `8020`
    - SPP: `802001`, UP: `802002`, Jamiyyah: `802003`, Pendaftaran: `802004`, Ekskul TK: `802005`, Ekskul SD: `802006`, Ekskul SMP12: `802007`, Ekskul SMP55: `802008`
  - **Bank Syariah Indonesia (BSI)**: Kode Bank `451`, Kode Institusi `3656`
    - SPP: `365601`, UP: `365602`, Jamiyyah: `365603`, Pendaftaran: `365604`, Ekskul TK: `365605`, Ekskul SD: `365606`, Ekskul SMP12: `365607`, Ekskul SMP55: `365608`
- **Format Nomor VA (16 Digit)**:
  - Muamalat: `8020` + `[Kode Biaya 2 digit]` + `[Tahun Ajaran 4 digit e.g. 2627]` + `[ID Siswa padded 6 digit]`
  - BSI: `3656` + `[Kode Biaya 2 digit]` + `[Tahun Ajaran 4 digit e.g. 2627]` + `[ID Siswa padded 6 digit]`
- **Arsitektur Pendaftaran Tagihan ke e-SPP**:
  - Setiap checkout membuat billing ke e-SPP dengan mendaftarkan 2 channel sekaligus: `bmi_billing` (Muamalat) & `bsm_billing` (BSI).
  - Pilihan bank yang dipilih orang tua (`bank=muamalat` atau `bank=bsi`) disimpan di metadata dan dijadikan nomor VA utama di UI invoice dan instruksi pembayaran.
  - Callback webhook e-SPP (`/api/payment-webhook/{uuid}`) dan cron poller (`payments:poll-billing-va`) memverifikasi status pelunasan multi-bank melalui `all_va`.
  - **Notifikasi Pembayaran Berhasil**: `PaymentReceiptNotifier` (dipanggil dari `PaymentAllocator::settle()`) mengirim struk pembayaran ke wali via **email saja** (gateway Sendago, mode log-only bila kredensial kosong; jalur WhatsApp dihapus 18-09-2026 — bel in-app wali tetap baca feed payments). Idempotent lewat `notification_logs` (template `payment_receipt`) — callback ganda tetap 1 struk. Berlaku untuk semua jalur pelunasan: webhook, poller, simulasi dev, dan tunai TU.
- **UI Wali Murid**:
  - Pemilihan channel Bank Muamalat (147) vs BSI (451) di floating basket bar dan modal custom payment.
  - Tampilan rincian invoice & instruksi pembayaran lengkap untuk BSI Mobile (Institusi / Akademik 3656 & VA), ATM BSI, Muamalat DIN, ATM Muamalat, serta Transfer Antar Bank.

---

## 🌐 Server Produksi & Konfigurasi Host
- **Node** (sejak 2026-09-22, topologi lengkap di `../infra/inventory.yml`):
  - `siakad-app-1` — wg `10.20.30.21`, publik `139.190.97.177` — web + queue + **scheduler** + server NFS storage
  - `siakad-app-2` — wg `10.20.30.22`, publik `139.190.97.178` — web + queue saja
- **Akses**: `ssh -i /Users/yapi/Adi/SSH/y4p1.pem pmb-siakad@10.20.30.2x` lewat WireGuard (SSH publik ditutup). App di `~/siakad-app`.
- **Scheduler hanya di app-1**: service `scheduler` di profile compose `scheduler`, cuma `.env` app-1 yang berisi `COMPOSE_PROFILES=scheduler`.
- **Database**: cluster Patroni bersama PMB (`DB_HOST=10.20.30.1`, port 5000), bukan postgres lokal.
- **Domain SIAKAD**: `https://siakad.yapinet.id` lewat Cloudflare tunnel `pmb-siakad-lb`.
- **Mekari Qontak**: kedua IP publik node SIAKAD diblok WAF Mekari (Alibaba ESA, RuleID 23800888) per 2026-12-01 — perlu di-unblock/whitelist oleh Mekari.
- Server lama `103.94.239.109` (box Odoo) **tidak lagi dipakai SIAKAD**.

---

## 🚀 Skrip Deployment & Pembaruan
- `deploy.sh`: **usang** — setup awal untuk box Odoo lama, jangan dipakai untuk topologi sekarang.
- `update.sh`: deploy rutin ke app-1 lalu app-2 (rsync, build, recreate, migrasi sekali dari app-1, refresh cache). `bash update.sh` atau `bash update.sh app-2`.
- `scripts/setup-ssl.sh`: Otomasi setup & renew sertifikat SSL Let's Encrypt.
- `scripts/nginx-siakad.conf`: Template Nginx host.

---

## 💳 Fitur Keuangan & Pembayaran Lainnya
- **Gateway**: Multi-Bank Virtual Account (e-SPP), SendagoPay Checkout & QRIS Invoices.
- **Inbound Webhook Endpoint**: `https://siakad.yapinet.id/api/webhooks/sendagopay` & `https://siakad.yapinet.id/api/payment-webhook/{uuid}`
- **Multi-Payment**: Wali murid dapat memilih banyak tagihan (multi-bulan per anak) dan membayar sekaligus dalam 1x checkout.
- **Custom / Partial Payment**: Mendukung pembayaran cicilan atau nominal custom per tagihan (`allow_installment = true`).
- **Kelola SPP & Tarif**: `/admin/tarif` (Katalog jenis biaya, tarif per unit, per tingkat, per tahun ajaran, modal kelola tahun ajaran, dan import tarif CSV).
- **Kelola Diskon & Beasiswa**: `/admin/diskon` (CRUD skema diskon persen/nominal dan penetapan diskon siswa per tahun ajaran).
- **Generate SPP Massal**: `/admin/generate` (Pratinjau batch & generate tagihan bulanan dengan diskon otomatis terhitung).
- **Filter Tahun Ajaran & Master Data**:
  - Pilihan filter tahun ajaran di seluruh modul admin (`/admin/siswa`, `/admin/tarif`, `/admin/tagihan`, `/admin/page.tsx`).
  - Master data tahun ajaran telah siap untuk `2026/2027`, `2027/2028`, dan `2028/2029`.
- **Fitur Import Massal (CSV/Excel)**:
  - **Import Data Siswa**: `/admin/siswa` (Upload CSV, auto match unit, buat kelas & rombel, link akun wali murid, serta unduh template CSV).
  - **Import Tarif SPP & Biaya**: `/admin/tarif` (Upload CSV nominal per unit, tingkat, dan tahun ajaran serta unduh template CSV).

---

## 🎨 Desain UI & Layout Responsif
- **Fullspan Modern Layout**: Seluruh portal (Admin, Guru, Wali) memanfaatkan lebar monitor besar (`w-full max-w-7xl 2xl:max-w-full`) dengan padding terstruktur.
- **Mobile First & Slide-over Drawer**:
  - `StaffShell` (`/admin` & `/guru`): Topbar responsif + drawer navigasi hamburger dengan backdrop blur.
  - `WaliShell` (`/dashboard`, `/tagihan`, `/pembayaran`, `/informasi`, `/anak/[ulid]`): Header terpadu + bottom quick-navigation bar + slide-over drawer di layar mobile.
- **Favicon Resmi**: Logo YAPI (`logo-yapi.png`) terpasang pada metadata icon dan apple-touch-icon.

---

## 📲 Gateway Notifikasi & Integrasi Lainnya
- **WhatsApp Gateway**: `https://api-sendago.adilabs.id` (Sendago WhatsApp)
- **Email Gateway**: `https://sendagomail.adilabs.id` (Sendago Mail)
- **PMB Handoff**: `POST /api/webhooks/pmb/students` (HMAC SHA-256)
- **Admin Akun**: `adisumardi888@gmail.com` (Role: Super Admin / Administrator)
- **7 Unit Sekolah** (daftar resmi 2026-09-09):
  1. Playgroup Sakinah Rawamangun (`PG-SAKINAH`)
  2. RA Sakinah Kebayoran Baru (`RA-SAKINAH`)
  3. TKI Al Azhar 13 Rawamangun (`TK-13`)
  4. SDI Al Azhar 13 Rawamangun (`SD-13`)
  5. SMPI Al Azhar 12 Rawamangun (`SMP-12`)
  6. SMPI Al Azhar 55 Jatimakmur (`SMP-55`)
  7. SMAI Al Azhar 33 Jatimakmur (`SMA-33`)
