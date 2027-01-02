# hardenix — Kullanım başvurusu

Her bayrak, dosya ve davranış ayrıntısıyla. Kısa hâli
[README_TR](../README_TR.md); İngilizcesi: [usage.md](usage.md).

- [Katmanlar ne yapar](#katmanlar-ne-yapar)
- [Kurulum](#kurulum)
- [Sıkılaştırma Seviyeleri](#sıkılaştırma-seviyeleri)
- [Kullanım](#kullanım)
- [Parametreler](#parametreler)
- [Profil YAML Formatı](#profil-yaml-formatı)
- [Yedekleme & geri alma](#yedekleme--geri-alma)
- [Raporlar](#raporlar)
- [CVE / Güvenlik Açığı Taraması](#cve--güvenlik-açığı-taraması)
- [Test Sonuçları](#test-sonuçları)

---

## Katmanlar ne yapar

### Sıkılaştırma — `--apply` / `--unapply`

- İlk değişiklikten **önce** yedek alır, sonra tekrar tarayıp before/after skoru
  raporlar
- `--unapply` sistemi apply öncesi **tam** haline döndürür: config'ler byte-byte,
  servis enable/disable durumu ve sıkılaştırmanın kaldırdığı paketler. Sıkılaştırmanın
  *eklediği* paketler — ve OpenSCAP'in kendisi — korunur: bu ayarları geri alır,
  uygulama silmez
- Paket doğrulama kuralları (`rpm_verify_*`) taranır ama hiç düzeltilmez: düzeltmeleri paketi
  yeniden kurar ya da izinlerini sıfırlar; bu da diğer sıkılaştırmayı geri alır ve kurcalama
  izini siler. Fail verirse hangi dosyaların farklı olduğunu `rpm -Va` gösterir
- `--dry-run` başarısız kuralları severity'ye göre listeler, hiçbir şey değiştirmez
- `--level 1` = temel, `--level 2` = sıkı (varsayılan)

### Açık yönetimi — `--scan-cve` / `--fix-cve`

- Kurulu paketleri satıcı OVAL feed'ine karşı kontrol eder (örn. Canonical USN);
  RHEL klonları bunun yerine aşırı raporlamayan native `dnf updateinfo` kullanır
- Severity gruplu özet + HTML rapor; `--fix-cve` **yalnızca** güvenlik
  güncellemelerini kurar, sonra doğrular

### Denetim — `--scan-lynis`

- [Lynis](https://github.com/CISOfy/lynis) sıkılaştırma endeksi (0-100), uyarılar
  ve öneriler — OpenSCAP'ten bağımsız bir ikinci görüş

### Güvenlik

> **Uzaktan apply'dan önce kontrol et (v1.28.10'da açık sorunlar):**
> - Yönetici kontrolleri LDAP/SSSD hesaplarını ve farklı `AuthorizedKeysFile` ayarını görmez.
>
> `--deadman` kullan ve konsol erişimini elinde tut.

- **Parola yaşı** — CIS, STIG ve ANSSI mevcut hesaplara parola süresi koyar. root'un ya da bir yöneticinin
  parolası bundan eskiyse (ya da 7 gün içinde dolacaksa) o kurallar dışarıda bırakılır ve hesaplar adıyla
  yazılır; yoksa anahtarla bile giremezlerdi. Uygulamak için parolayı değiştirip yeniden çalıştır. Diğer eski
  parolalı hesaplar yalnız adıyla yazılır: onların süresi dolar.
- **Dead-man switch** (`--deadman <dk>` / `--confirm`) — erişiminin sürdüğünü
  onaylamazsan otomatik geri alır. SSH üzerinden sıkılaştırmayı hayatta kalınabilir
  kılan şey budur.
- **Pre-flight kontrolleri** — `--apply` hiçbir şeye dokunmadan önce yedek için disk
  alanını, `/etc`'nin yazılabilir olduğunu ve paket yöneticisini başka bir sürecin
  (örn. `unattended-upgrades`) tutmadığını kontrol eder; biri bile tutmazsa sistem
  değişmeden durur.
- **SSH lockout uyarısı** — baseline `PermitRootLogin no` yapıyor; yani SSH'tan root
  olarak girdiğin kutuyu sıkılaştırmak, girdiğin kapıyı kapatıyor. root girişi hâlâ
  açıksa `--apply` ve `--dry-run` bunu prompt'tan önce **kuralın adıyla** söylüyor
  (konsoldan çalıştırsan da: `sudo` oturumun SSH olup olmadığını gizliyor) ve
  tam `sudo` yetkisi kalacak **ve** giriş yapabilen (SSH anahtarı ya da `sshd` kabul ediyorsa
  parola) root dışı bir hesap var mı diye bakıyor. Kalmıyorsa geriye tek yolun konsol olduğunu açıkça yazıyor.
- **Çalışan servis koruması** — aktif servisleri (**web, DNS, e-posta, FTP,
  proxy**, LDAP, SNMP, DHCP, TFTP, rsync, CUPS, NFS/SMB, autofs) tespit edip onları kaldıracak veya durduracak kuralları hariç tutmayı önerir; açık bir ufw güvenlik duvarı da aynı şekilde korunur
- **Güvenlik duvarı uyarısı** — firewalld kapalıysa ve baseline onu açabilecekse
  `--apply` ve `--dry-run`, erişilemez hale gelecek dinleyen portları listeler
- **sudo kilitlenme koruması** — seviye 2, `NOPASSWD` içeren her sudoers satırını yoruma
  alır. Giriş yapabilen (SSH anahtarı ya da `sshd` kabul ediyorsa parola) hiçbir hesapta tam
  `sudo` kalmıyorsa ve root'un parolası yoksa (bulut imajlarında olağan) kural hariç
  tutulur; aksi hâlde `--apply` ve `--dry-run` etkilenen hesapları adıyla yazar
- **su kilitlenme koruması** — CIS ve STIG baseline'ları `su`'yu tek bir gruba bırakır.
  Root'un parolası varsa ve giriş yapabilen hiçbir hesapta tam `sudo` ya da o grubun üyeliği
  kalmıyorsa su kuralı hariç tutulur; böylece root parolasıyla root olunabilir
- **Kilitlenme kontrollerinin göremedikleri** — yerel hesaplara ve `AuthorizedKeysFile`'ın
  gösterdiği anahtar dosyalarına bakılır. Çalışan bir dizin servisi (SSSD, nslcd, winbind, NIS),
  `AuthorizedKeysCommand` ya da `TrustedUserCAKeys` varsa `--apply` ve `--dry-run` bunların
  kontrol edilmediğini söyler
- **Salt-okunur gerçekten salt-okunurdur** — tüm tarama modları ve `--dry-run`
  sisteme hiçbir şey yazmaz
- Gözetimsiz çalıştırma için `--yes`, pipeline'ı kapıda durdurmak için `--min-score <N>`

### Yerleşik

Profil bazlı **exclusions** (kural / servis / path), **hooks** (pre-hardening /
post-hardening / on-rollback) ve profilden üretilen **XCCDF tailoring** dosyası.

---

## Kurulum

```bash
git clone https://github.com/murat-akpinar/hardenix.git
cd hardenix
chmod +x linuxharden.sh

# OpenSCAP + SCAP içeriklerini otomatik kur (tüm distrolarda çalışır)
sudo ./linuxharden.sh --install
```

`--install` aşağıdakileri otomatik yapar:

- Distro'yu tespit eder (`apt-get` / `dnf` / `zypper`)
- Ubuntu'da `universe` reposunu etkinleştirir
- `openscap` ve distro'ya uygun SSG paketini kurar
- Ubuntu 24.04 ve Debian 13 gibi repo'su yetersiz sistemlerde SCAP içeriğini GitHub'dan indirir (`/usr/share/xml/scap/ssg/content/` altına koyar)
- İkinci görüş denetimi için Lynis'i kurar (best-effort; tek başına tekrar: `--install-lynis`)

---

## Sıkılaştırma Seviyeleri

| | **Level 1** (`--level 1`) | **Level 2** (`--level 2`, varsayılan) |
|---|---|---|
| Amaç | Günlük kullanım için temel güvenlik | Yüksek güvenlik / regülasyon |
| Etki | Pratik, bozma riski düşük | Bazı fonksiyonları kısıtlayabilir |
| Örnek | Parola politikası, dosya izinleri | Zorunlu denetim (auditd), mount kısıtları, ek servis kaldırma |
| Tipik kullanıcı | Çoğu sunucu | Bankacılık, kamu, hassas veri |

```bash
sudo ./linuxharden.sh --apply --level 1    # temel
sudo ./linuxharden.sh --apply --level 2    # sıkı (varsayılan)
```

> `--level`, baseline'ı seçmenin tek yoludur; belirtilmezse Level 2 (sıkı) varsayılır.

### Yalnız yüksek severity'li kurallar

`--only-severity high`, tam profilin fazla riskli olduğu makineler için ilk adımdır:

```bash
sudo ./linuxharden.sh --dry-run --only-severity high   # ne değişecek?
sudo ./linuxharden.sh --apply --only-severity high
sudo ./linuxharden.sh --unapply                        # diğer apply'lar gibi geri alır
```

- Seçilen `--level`'ın yalnız SCAP'in `high` dediği kurallarını uygular: level 2'de Ubuntu 24.04'te
  510 kuralın 16'sı, Rocky 9'da 401 kuralın 19'u. Dışarıda kalan kural sayısı severity'ye göre yazılır.
- O çalıştırmanın skorları yalnız bu kuralları kapsar. `--scan` yine profilin tamamını ölçer.
- `high` bir kural daha düşük bir kurala bağlı olabilir. RHEL ailesinde `no_empty_passwords`, PAM'i
  authselect yönetene kadar başarısız kalır; onu bir `medium` kural ayarlar. Böyle kurallar listede
  başarısız görünür.
- Yalnız `--apply` ve `--dry-run` ile çalışır.

### DISA STIG

`--level stig`, Ubuntu 22.04/24.04 ve RHEL/Rocky/AlmaLinux 8, 9 ve 10'da DISA STIG profilini seçer.
SSG diğer dağıtımlar için STIG yayımlamıyor; orada bu seçenek başka profile geçmez, hata verir.
"Level 3" değil, ayrı bir baseline'dır: bir sözleşme ya da mevzuat STIG istiyorsa kullanın.

En çok şeyi değiştiren seçenektir. Önce `--dry-run --level stig` çalıştırın, `--deadman` ile uygulayın:

- **SSH anahtarları (RHEL ailesi):** FIPS kripto politikası yüzünden SSH, ed25519 ve güvenlik
  anahtarı (`sk-`) türlerini reddeder. Hiçbir yöneticinin RSA ya da ECDSA anahtarı yoksa politikayı
  yazan bütün kurallar hariç tutulur ve bu ekrana yazılır.
- **Programlar (RHEL ailesi):** `fapolicyd`, paketten gelmeyen programları root dışındaki
  kullanıcılar için engeller. `usbguard`, sonradan takılan USB aygıtlarını engeller.
- **sssd (Ubuntu):** profil `sssd`'yi oturum alanı (domain) tanımlamadan kurup açar; siz tanımlayana
  kadar `sssd.service` hatalı görünür. Yerel oturumlar çalışmaya devam eder.
- **Depolar (RHEL 9 ailesi):** EPEL kapatılır; Lynis oradan güncelleme alamaz.
- **Bilerek dışarıda bırakılanlar:** `/etc/*.keytab` dosyalarını silen kural (RHEL 8 ailesi; etki alanına bağlı
  makinede AD/IPA oturumları kesilirdi) ve root'un postasını uydurma bir adrese yönlendiren kural (RHEL 9 ve 10
  aileleri; Debian 12 `--level 2` ve openSUSE Leap 16'da da dışarıda).
- **FIPS modunun kendisi açılmaz**; ayrı disk bölümleri, disk şifreleme ve önyükleyici parolası
  da kurulmaz. Bu kurallar başarısız görünmeye devam eder.
- `--unapply` diğer seviyeler gibi geri alır. RHEL ailesinde `/var/log/faillock` için bir SELinux
  etiket kuralı kalır; zararsızdır. Eklenen paketler de kalır; `libreswan` paketinin kendi sysctl
  ayarları ICMP yönlendirmelerini kapalı tutar.

### openSUSE Leap 16

SSG'de Leap 16 için tek profil var: STIG kurallarından derlenmiş "General Purpose
Operating System". `--level 1` ve `--level 2` ikisi de onu kullanır. DISA STIG
değildir, bu yüzden `--level stig` hata verip durur. Puanın %70 civarında kalması
beklenir: birçok kuralın openSUSE için otomatik düzeltmesi yok.

Profil, Leap'i bozan kuralları dışarıda bırakır; her birinin açıklaması
`profiles/opensuse-leap-16.*.yml` içinde:

| Kural | Neden |
|-------|-------|
| `sudoers_validate_passwd` | `/usr/etc/sudoers`'ı gizleyen bir `/etc/sudoers` oluşturur: kimsede sudo kalmaz |
| `service_usbguard_enabled`, `package_usbguard_installed` | İlke yazılmaz, konsol klavyesi dahil her USB aygıtı engellenir |
| `audit_rules_privileged_commands_ssh_keysign` | Leap'te olmayan bir dizini yazar; `auditd` açılmaz |
| `audit_rules_system_shutdown` | Denetim hata verince kernel panic |
| `require_singleuser_auth`, `require_emergency_target_auth` | İlkinin düzeltmesi çalışan apply'ı durdurur ve `rescue.service`'i bozar; ikincisi paketin unit dosyasını değiştirir |
| `banner_etc_issue`, `dconf_gnome_login_banner_text` | Metin, makinenin ABD hükûmetine ait olduğunu söyler |

Her ara sürümün kendi CVE feed'i olduğu için kendi profili de var. Yeni bir sürüm
(16.2) yeni bir profil dosyası ister.

---

## Kullanım

```bash
# 1. Bağımlılıkları kur (ilk kez)
sudo ./linuxharden.sh --install

# 2. Neyin değişeceğini önce gör — sisteme dokunmaz
sudo ./linuxharden.sh --dry-run

# 3. Sıkılaştırma uygula (yedek alır → uygular → doğrular) — varsayılan Level 2 (sıkı)
sudo ./linuxharden.sh --apply

# Sıkılaştırma seviyesini doğrudan seç
sudo ./linuxharden.sh --apply --level 1     # CIS Level 1 (temel)
sudo ./linuxharden.sh --apply --level 2     # CIS Level 2 (sıkı)

# Sıkılaştırmayı geri al (backup'tan config'leri restore eder)
sudo ./linuxharden.sh --unapply

# Tam durum taraması (compliance + Lynis denetimi + CVE)
sudo ./linuxharden.sh --scan

# HTML + JSON rapor üret
sudo ./linuxharden.sh --scan --format both

# Yalnız Lynis denetimi (hardening index + uyarılar)
sudo ./linuxharden.sh --scan-lynis

# Kurulu paketleri bilinen CVE'lere karşı tara (OVAL feed)
sudo ./linuxharden.sh --scan-cve

# Mevcut güvenlik güncellemelerini kur, sonra tekrar tara
sudo ./linuxharden.sh --fix-cve
sudo ./linuxharden.sh --scan-cve

# OpenSCAP paketlerini tamamen kaldır (önce hardening'i geri alır)
sudo ./linuxharden.sh --uninstall

# Yerel .yml profil kullan
sudo ./linuxharden.sh --scan --conf ./profiles/ubuntu-22.04.yml
```

SSH üzerinden [dead-man switch](../README_TR.md#güvenli-uzaktan-sıkılaştırma-dead-man-switch) kullan;
pipeline için bkz. [Otomasyon / CI](../README_TR.md#otomasyon--ci).

---

## Parametreler

`--help` ile aynı şekilde bölündü: önce günlük set, gerisi katlanmış halde.

### Günlük

| Parametre | Açıklama |
|-----------|----------|
| `--install` | Tarama motorlarını kurar: OpenSCAP + SCAP içeriği + Lynis |
| `--scan` | Tam durum taraması: compliance + Lynis denetimi + bilinen CVE'ler (eksik katman atlanır) |
| `--apply` | Sıkılaştırma uygular (yedek → uygula → doğrula) |
| `--unapply` | Sistemi apply öncesi haline döndürür (OpenSCAP'i korur) |
| `--fix-cve` | Yalnızca mevcut güvenlik güncellemelerini kurar |
| `--auto-updates <on\|off>` | Güvenlik güncellemelerini her gün kendiliğinden kurar ([ayrıntılar](#otomatik-güvenlik-güncellemeleri)) |
| `--last` | Son taramanın kutusunu diskten tekrar basar — tarama yapmaz |
| `--diff` | `latest` yedeğini alan apply'ın hangi kuralları düzelttiğini (fail → pass) ve bozduğunu (pass → fail) önceki/sonraki taramalarından listeler — tarama yapmaz |
| `--level <1\|2\|stig>` | Sıkılaştırma seviyesi: `1` = CIS Level 1 (temel), `2` = CIS Level 2 (sıkı, varsayılan), `stig` = [DISA STIG](#disa-stig) |
| `--only-severity high` | `--apply` ya da `--dry-run` ile: seviyenin yalnız [yüksek severity'li kuralları](#yalnız-yüksek-severityli-kurallar) |
| `--dry-run` | `--apply`'ın neyi değiştireceğini severity'ye göre gösterir — hiçbir şey değiştirmez. Başka bir modla hata verir, hiçbir şey çalışmaz |
| `--yes` | Her prompta evet varsayar (etkileşimsiz / CI) |
| `--deadman <dk>` | `--apply` ile: `<dk>` dakika sonra `--confirm` yoksa otomatik geri al |
| `--confirm` | Sıkılaştırmayı korur — bekleyen otomatik geri almayı iptal eder |
| `--from <zaman damgası>` | `--unapply` ile: `latest` yerine o yedeğe dön (örn. `20261204_203042`) |

<details>
<summary><b>Geri kalan her şey</b> — tek katmanlı taramalar, raporlama, CI, ince ayar</summary>

**Tek katman çalıştır.** `--scan` zaten üçünü birden yapıyor; birini tek başına
istediğinde bunlara başvur.

| Parametre | Açıklama |
|-----------|----------|
| `--scan-compliance` | Yalnız compliance taraması (OpenSCAP) |
| `--scan-lynis` | Yalnız Lynis denetimi: hardening index (0-100) + uyarılar |
| `--scan-cve` | Yalnız bilinen-CVE taraması (satıcı OVAL feed'i, RHEL klonlarında `dnf` errata) |
| `--schedule <zaman>` | `--scan`'i systemd timer ile çalıştırır: `daily`, `weekly` ya da bir [OnCalendar](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html) ifadesi ([ayrıntı](#zamanlı-tarama)) |
| `--unschedule` | O timer'ı kaldırır; raporlar kalır |
| `--install-openscap` | Yalnız OpenSCAP + SCAP içeriği kurar |
| `--install-lynis` | Yalnız Lynis kurar (RHEL ailesi: EPEL gerekir) |
| `--uninstall` | Hardening'i geri alır, sonra OpenSCAP + SCAP paketlerini kaldırır |

**Raporlama ve CI**

| Parametre | Açıklama |
|-----------|----------|
| `--format <tip>` | `html` \| `json` \| `both` (varsayılan: html; `--schedule` ile json) |
| `--min-score <N>` | Uyumluluk skoru N'in altındaysa `2` ile çık (CI barajı). OpenSCAP'in karar veremediği kural (`error`, `unknown`) skoru düşürür |
| `--fail-on <severity>` | Bekleyen bir CVE en az `critical` \| `high` \| `medium` \| `low` ise `2` ile çık (CI barajı; yalnız `--scan`, `--scan-cve` ve `--schedule`) |
| `--full` | Listeyi ekrana kırpmak yerine tüm bulguları yazdır |
| `--version` | Yalnız sürümü yazdır — tek satır, root gerekmez |

**İnce ayar**

| Parametre | Açıklama |
|-----------|----------|
| `--keep <N>` | En yeni N yedeği (varsayılan 5) ve tarama/dry-run sırasında her rapor türünden en yeni N çalıştırmayı (varsayılan 30) tut; `0` = hepsi |
| `--timeout <dk>` | N dakikayı aşan oscap çalışmasını öldür ve `1` ile çık (varsayılan 60, `0` = kapalı) |
| `--refresh-feed` | OVAL feed'ini 24 saatlik cache yerine yeniden indir |
| `--conf <dosya>` | Gömülü profil yerine yerel bir .yml profili kullan |
| `--report-dir <dizin>` | Raporların yazılacağı yer (varsayılan `/var/lib/linuxharden/reports`) |
| `--with-epel` | `--install` RHEL ailesinde EPEL'i etkinleştirsin (Lynis orada) |

</details>

### Konsol dostu çıktı

`--scan` makinenin kendi konsolunda okunmak üzere tasarlandı; orada scrollback
yok. Çıktı **tek bir duruş kutusuyla** biter — üç katman ve önemli bulgular:

```
  ┌─ hardenix 1.5.0 · Ubuntu 24.04.4 LTS · CIS Level 1 (basic) ──────────────┐
  │  Compliance   92.9 %    245 pass · 19 fail                               │
  │  Failing      19        2 high · 12 medium · 5 low                       │
  │  Lynis        58/100    12 warnings · 41 suggestions                     │
  │  CVE          340       8 critical · 44 high · 92 advisories             │
  ├──────────────────────────────────────────────────────────────────────────┤
  │  HIGH    package_telnetd_removed                                         │
  │  HIGH    sshd_disable_root_login                                         │
  │  MEDIUM  mount_option_tmp_nodev                                          │
  │  … +16 more failing rules                                                │
  ├──────────────────────────────────────────────────────────────────────────┤
  │  reports/scan_20260815_141230.html                                       │
  └──────────────────────────────────────────────────────────────────────────┘
```

**Failing** satırı fail sayısını severity'ye göre ayırır. Kırpılmış listeyi
kullanılabilir yapan şey budur: tek başına `… +16 more failing rules` o 16'nın
içinde ne olduğunu söylemiyor, `19 fail` de eyleme dönüşmüyor — `2 high` dönüşüyor.

Geniş terminalde başarısız kurallar **severity başına bir sütun** olarak
diziliyor; her sütunun kendi sayısı ve kendi `… +N more` satırı var, böylece kutu
yüksekliği hangi severity baskınsa ona bağlı kalmıyor:

```
  ├────────────────────────────────────────────────────────────────────────┤
  │  HIGH (4)              │ MEDIUM (94)            │ LOW (22)             │
  │  grub2_password        │ account_disable_post…  │ grub2_audit_argument │
  │  grub2_uefi_password   │ accounts_maximum_age…  │ kernel_module_cramf… │
  │  no_empty_passwords…   │ … +92 more             │ … +20 more           │
```

Sütunlar yalnız okunabilir kaldıkları yerde çıkar — hücre 20 karakterin altına
inince kural adı birden çok kuralın paylaştığı bir öneke çöküyor, o yüzden dar
konsol ve yönlendirilmiş çıktı düz severity sıralı listeyi koruyor. Kutu
terminale göre boyutlanır, hep tek ekrana sığar; ASCII banner kısa terminalde
tek satıra iner.

**Çıktı terminale gitmiyorsa hiçbir şey düşmez.** Dosyaya yönlendir, boruya ver
ya da CI'da çalıştır — kutu *bütün* başarısız kuralları listeler; `--full`
terminalde de aynısını yapar. `--format json` her iki durumda da etkilenmez.
Tek katmanlı modlar (`--scan-compliance`, `--scan-lynis`, `--scan-cve`) kendi
özet kutularını ve orijinal severity-gruplu listelerini korur.

### Çıkış kodları

| Kod | Anlamı |
|-----|--------|
| `0` | Başarılı (`--help` dahil) |
| `1` | Hata: kullanım hatası, bilinmeyen/çakışan bayrak, eksik bağımlılık, kullanılabilir yedek yok, geri alınacak sıkılaştırma kaydı yok, yedek alınamadı, geri alma eksik kaldı, yamalama başarısız, `--fail-on` verildi ama CVE taraması tamamlanmadı |
| `2` | `--min-score N` barajı: uyumluluk skoru eşiğin altında; ya da `--fail-on`: bekleyen bir CVE verilen severity'de veya üstünde |

Kullanım hatası her zaman sıfırdan farklı döner; yanlış yazılmış bir bayrak
temiz koşu gibi görünmek yerine pipeline'ı kırar. `--apply`, `--deadman`
verilsin ya da verilmesin, başarıda `0` döner.

---

## Profil YAML Formatı

```yaml
meta:
  distro: ubuntu
  version: "22.04"

packages:
  manager: apt-get
  oscap: openscap-utils
  ssg: ssg-base ssg-debderived

scap:
  xml_path: /usr/share/xml/scap/ssg/content/ssg-ubuntu2204-ds.xml
  # --scan-cve için satıcı OVAL feed'i (Ubuntu USN; .bz2/.gz otomatik açılır)
  oval_url: https://security-metadata.canonical.com/oval/com.ubuntu.jammy.usn.oval.xml.bz2
  profiles:
    production:  xccdf_org.ssgproject.content_profile_cis_level2_server  # --level 2
    development: xccdf_org.ssgproject.content_profile_cis_level1_server  # --level 1

backup:
  config_dirs:
    - /etc/ssh
    - /etc/sysctl.d
    - /etc/security
    - /etc/pam.d
    - /var/lib/pam              # apt dağıtımları: /etc/pam.d ile birlikte olmalı
    - /usr/share/pam-configs    # apt dağıtımları: /etc/pam.d ile birlikte olmalı

exclusions:
  rules:    []        # XCCDF rule ID'leri — tailoring dosyasına eklenir
  services: []        # Yedekten çıkarılacak servisler
  paths:    []        # Yedekten çıkarılacak path'ler

hooks:
  pre_hardening:  ""  # --apply öncesi çalışır
  post_hardening: ""  # --apply sonrası çalışır
  on_rollback:    ""  # --unapply sırasında çalışır
```

`config_dirs`'e `/etc/selinux` yazma: arşivden dönen policy deposu makineyi bir sonraki
açılışta dondurabilir. Yazılırsa hardenix yalnız `/etc/selinux/config`'i yedekler.

---

## Yedekleme & geri alma

`--apply` her çalışmada, değişiklik yapmadan önce `/var/lib/linuxharden/<tarih>/`
altına yedek alır:

```
/var/lib/linuxharden/
├── 20260524_153000/
│   ├── configs.tar.gz          # Yedeklenen tüm config dizinleri
│   ├── absent_paths.txt        # O an var olmayan config yolları
│   ├── password_aging.txt      # Hesap başına parola yaşı (hash yok)
│   ├── accounts_changed.txt   # Apply'ın değiştirdiği shell ve parola kilitleri (hash yok)
│   ├── groups_removed.txt     # Apply'ın sugroup ve shadow gruplarından çıkardığı üyeler
│   ├── account_perms.txt      # /etc/passwd, shadow, group izin ve sahipliği (içeriği değil)
│   ├── perms.jsonl             # Log, boot, ev dizini nokta dosyaları ve bazı /etc izinleri
│   ├── services_enabled.txt    # Yedek anındaki enabled servisler
│   ├── services_enabled_after.txt  # …ve remediation'dan hemen sonra
│   ├── services_active.txt     # Yedek anında çalışan servisler
│   ├── packages.txt            # Yedek anındaki kurulu paketler
│   ├── packages_removed.txt    # Remediation'ın kaldırdıkları
│   ├── before_revert_*.tar.gz  # --unapply'ın bulduğu config dosyaları
│   ├── manifest.conf           # Metadata (distro, profil, hook bilgisi)
│   ├── profile.yml             # O anki profil kopyası, --unapply bunu kullanır
│   ├── sysctl_before.txt       # Yedek anındaki kernel ayarları
│   ├── pre_hardening.arf       # Uygulama öncesi tarama
│   └── post_hardening.arf      # Uygulama sonrası tarama
└── latest -> 20260524_153000/  # --unapply / --uninstall buraya bakar
```

Sıkılaştırılmış sistemde tekrar apply yapmak `latest`'i taşımaz; `--unapply` hep
**ilk** apply'dan önceki hâle döner. Yedek dizinlerini yalnız root okuyabilir (0700):
SSH host private key'leri ve `sudoers` içerirler.

`--unapply` sistemi apply öncesi **tam** haline döndürür:

- Config dosyaları *tam* restore edilir — hardening'in yedeklenen bir dizinde
  **oluşturduğu** dosyalar da silinir (düz `tar x` bunları bırakırdı).
  Apply'dan sonra oraya eklenen dosyalar korunur; v1.11.6 öncesi yedekler bunları
  ayırt edemez, onları da siler. Hardening'in eklediği paketlerin dosyaları da kalır;
  hardening'in değiştirdikleri apt ve dnf kullanan sistemlerde paketteki hâline döner
  (paket indirilir). openSUSE'de silinir ya da sıkılaştırılmış kalır.
- **Sonradan yaptığın değişiklikler de geri alınır.** Yedeklenen yollardaki her dosya apply öncesi içeriğine döner;
  apply'dan sonra senin yaptığın değişiklikler dahil (`/etc/fstab`, `/etc/default`, depo dosyaları). `--unapply`
  apply'ı izleyen günler için bir geri alma, aylar sonra sıkılaştırmayı kaldırma yolu değil.
- Hardening'in değiştirdiği kernel ayarları çalışan sistemde eski değerine döner. Kernel'in düşürmeye izin
  vermediği değer uyarıyla birlikte reboot'a kadar kalır. v1.29.14 öncesi yedeklerde bu kayıt yok.
- Apply'ın durdurduğu servis, öncesinde çalışıyor ve enabled idiyse yeniden başlatılır. v1.29.15 öncesi
  yedeklerde bu kayıt yok.
- Eski haline getirilemeyen servis (enable/disable) koşuyu "Revert INCOMPLETE" ile bitirir.
- Parola yaşı (min/max/warn/inactive gün) geri yüklenir; parolalar değiştirilmez.
- Sıkılaştırmanın kapattığı shell'ler ve kilitlediği parolalar (sistem hesapları) geri yüklenir. Parolası boş
  olan hesap, uyarıyla kilitli kalır.
- Sıkılaştırmanın `sugroup` ve `shadow` gruplarından çıkardığı kullanıcılar geri eklenir.
- Hardening'in **kaldırdığı** paketler, değiştirilmiş config dosyalarıyla birlikte yeniden kurulur.
- Servis enable/disable durumu geri yüklenir (masked unit'ler önce unmask edilir).
- Hardening'in **eklediği** paketler ve OpenSCAP **korunur** — `--unapply` ayarları
  geri alır, uygulama silmez. Geri alıp OpenSCAP'i de kaldırmak için `--uninstall`.
- Config dosyalarının geri almadan hemen önceki hali yedek dizinine kaydedilir.
  Kendi değişikliğini geri getirmek için:
  `sudo tar xzf /var/lib/linuxharden/<zaman damgası>/before_revert_<zaman damgası>.tar.gz -C / etc/<dosya>`
- Sıkılaştırma kaydı olmayan sistemde hiçbir şey değiştirmez ve 1 ile çıkar; yine de
  geri yüklemek için yedeği `--from <zaman damgası>` ile ver.
- Bir config dosyası, parola yaşı ya da paket geri yüklenemezse "Revert INCOMPLETE"
  der ve 1 ile çıkar.

---

## Raporlar

`/var/lib/linuxharden/reports/` altına kaydedilir (`--report-dir <dizin>` ile
değiştirilebilir). Yol çalışma dizinine göre değil sabit; böylece cron/systemd
çalıştırması beklediğin yere yazıyor ve `--last` dünkü taramayı bulabiliyor:

| Dosya | İçerik |
|-------|--------|
| `scan_<tarih>.html` | Görsel HTML raporu (oscap-report) |
| `scan_<tarih>.arf` | Ham ARF/XML çıktısı |
| `scan_<tarih>.json` | Özet: pass/fail sayıları, skor, failed rule listesi; ikisi de olmayan kurallar için `unverified` (ham sonuç başına sayı) ve `unverified_rules` |
| `cve_<tarih>.html` | `--scan-cve`'den CVE/OVAL raporu (Debian, openSUSE: yalnız kararları içeren `.xml`) |
| `history.jsonl` | Tarama başına bir satır: skor, CVE sayısı, Lynis endeksi |

Eski raporlar budanır: her türden (uyum taraması, dry-run, CVE, Lynis) en yeni 30
çalıştırma, ya da `--keep N` kadarı tutulur (`--keep 0` hepsini tutar). `--report-dir`
altında da yalnız hardenix'in bu biçimde adlandırdığı dosyalar silinir.

`history.jsonl` hiç budanmaz. Her `--scan`, `--scan-compliance`, `--scan-cve` ve
`--scan-lynis` çalıştırması bir satır ekler; makinenin zaman içindeki durumu izlenebilir:

```json
{"timestamp": "2026-12-30T09:15:02Z", "version": "1.15.0", "mode": "scan", "level": 2, "score": 65.3, "cve_count": 12, "lynis_index": 64}
```

`null`, o sayının ölçülmediğini gösterir (katman çalışmadı ya da başarısız oldu), sıfır
demek değildir. Örnek: `jq -r '[.timestamp, .score, .cve_count] | @tsv' history.jsonl`.

Root olarak her çalıştırma ayrıca `/var/lib/linuxharden/logs/run-<tarih>-<pid>.log`'a düz metin
bir iz bırakır (yalnız root okur, en yeni 100 tutulur): sürüm, argümanlar, zaman
damgalı her durum satırı ve çıkış kodu — cron'dan ya da dead-man zamanlayıcısından
çalışan bir apply'ın gerçekte ne yaptığının kaydı.

### Zamanlı tarama

Her gün yeni CVE yayımlanıyor, tek seferlik tarama çabuk eskiyor:

```bash
sudo ./linuxharden.sh --schedule daily --fail-on high        # ya da weekly, 'Mon 03:00', ...
sudo systemctl start hardenix-scan.service                   # hemen dene
systemctl status hardenix-scan.service                       # failed = tarama hatası ya da eşik aşıldı
sudo ./linuxharden.sh --unschedule
```

Bu komut `hardenix-scan.timer`'ı kurar. Timer `--scan --yes` çalıştırır ve yalnız rapor
üretir; sıkılaştırmayı değiştirmez, güncelleme kurmaz. `--level`, `--conf`, `--format`,
`--report-dir`, `--keep`, `--timeout`, `--refresh-feed`, `--min-score` ve `--fail-on`
taramaya aktarılır. `--schedule`'ı yeniden çalıştırmak önceki zamanlamanın yerine geçer.

- Tarama 15 dakikaya kadar (rastgele) geç başlar; makine kapalıyken kaçan tarama
  açılışta yapılır.
- `--min-score` ya da `--fail-on` eşiği tutmazsa servis başarısız sayılır ve
  `systemctl --failed` listesinde görünür. E-posta ya da webhook bildirimi henüz yok.
- Timer, script'in ve profilin `/var/lib/linuxharden/scheduled/` altındaki, yalnız
  root'un erişebildiği kopyasını çalıştırır. **hardenix'i güncelledikten sonra
  `--schedule`'ı yeniden çalıştır.**
- `--apply` ve `--unapply` timer'a dokunmaz; `--uninstall` kaldırır.

---

## CVE / Güvenlik Açığı Taraması

Uyumluluk sıkılaştırması saldırı yüzeyini azaltır, ama kurulu paketlerde hangi
**bilinen, yayınlanmış açıkların** olduğunu söylemez. `--scan-cve` bu ikinci katmanı
aynı OpenSCAP motoruyla, satıcının OVAL feed'ini kullanarak kapatır:

```bash
sudo ./linuxharden.sh --scan-cve
```

```
  ┌─ CVE Scan Summary ───────────────────────────┐
  │  Vulnerable CVEs       : 21                   │
  │  Fixing advisories     : 1                    │
  └──────────────────────────────────────────────┘
  8 High  ·  8 Medium  ·  5 Low

  Vulnerable CVEs:
    High      CVE-2026-31676     USN-8373-1
    High      CVE-2026-43284     USN-8373-1
    ...
```

Liste **CVE-merkezlidir** (herkes CVE ile arar); USN yalnızca düzeltmeyi getiren
advisory referansı olarak gösterilir. Tam liste HTML raporda.
Ubuntu/Debian'da önce bir **advisory listesi** gelir — kurulacak her güncelleme için
tek satır, en kötüsü önce — çünkü tek bir kernel advisory'si 1000+ CVE taşıyıp diğer
tüm paketleri ekrandan itebilir. Dağıtım arşivi dışından gelen paketler (Docker,
GitLab, yerel `.deb` ve `.rpm`) dnf'li sistemlerde de bir uyarıda listelenir: vendor
verisi onları bilmez, tarama da bilemez. EPEL paketleri listelenmez, çünkü EPEL kendi
advisory'lerini yayımlar. Her CVE satırı etkilenen paketi de yazar (`glib2.0`, `kernel`, …): CVE
numarası vendor'dan bağımsızdır, web'de aranınca çoğu zaman başka bir vendor'ın
sayfası çıkar. Tarama, **otomatik güvenlik güncellemelerinin** (unattended-upgrades /
dnf-automatic) gerçekten çalışıp çalışmadığıyla biter: config'te "açık" olması
yetmez — son çalışma 7 günden eskiyse ya da paket listeleri 7 günden uzun süredir
yenilenmediyse uyarır (o durumda kuracak bir şey bulamaz ve yine "başarılı" biter).
Son çalışma hata verdiyse ya da timer çalışmıyorsa da uyarır. apt'de elle başlatılan
çalışma (`unattended-upgrade`), sonraki günlük çalışmaya kadar başarısız gibi görünür;
diğer sistemlerde yalnız timer'ın başlattığı çalışmanın tarihi yazılır.

- OVAL feed'i (profildeki `scap.oval_url`) indirilir, Python ile açılır (`bzip2`/`gzip`
  binary'sine gerek yok) ve 24 saat önbelleğe alınır.
- `--fix-cve` yalnızca mevcut **güvenlik** güncellemelerini kurar (kernel dahil) — onay
  sormadan önce çalışan kernel'i ve bu turda kurulacak kernel'i yazar; `--scan-cve`'yi
  tekrar çalıştırarak temizlendiğini doğrula.
- **Çekirdek yaması reboot'a kadar devrede değildir.** Makine yeni kurduğu
  çekirdekten eskisiyle çalışmaya devam ediyorsa `--fix-cve` bunu açıkça söyler —
  reboot edilene dek kutu açık kalır ve `--scan-cve` o CVE'leri raporlamayı
  sürdürür. Bu bayat sonuç değil, doğru sonuçtur.
- openSUSE Leap'te özet advisory sayısı göstermez: SUSE feed'inde her CVE için ayrı kayıt var, kaç
  güncellemenin bunları düzelttiği yazmıyor.
- openSUSE Leap ve `dnf` sistemlerinde, kurulu birkaç paketi etkileyen CVE'de bunlardan biri ve `(+N)`
  görünür; hepsi rapor dizinindeki `cve_<ts>.xml` (openSUSE) ya da `cve_<ts>.txt` (`dnf`) dosyasında.
- Feed 24 saat önbelleklenir; yeniden indirmek için **`--refresh-feed`** ver.
  Satıcılar her gün advisory yayımladığı için cache'li feed bir gün geride kalabilir.
- **`--fail-on <critical|high|medium|low>`**, bekleyen bir CVE en az bu severity'deyse
  `--scan-cve` ya da `--scan`'i `2` ile bitirir. CVSS sayısı değil severity alır, çünkü
  `dnf` yalnız bir kelime yayımlar (Important = high, Moderate = medium). Ubuntu
  CVE'leri, listedeki gibi, feed'de varsa CVSS severity'siyle sayılır, Ubuntu'nun kendi
  önceliğiyle değil; Negligible `low`'un altındadır.
  - **Severity'si bilinmeyen CVE sayılmaz**; kaç tane olduğu uyarıda yazar. Hiçbirininki
    bilinmiyorsa sonuç verilemez ve `1` döner. Debian'ın feed'inde severity yoktur, orada
    bekleyen her CVE bu sonuca götürür.
  - Başarısız ya da eksik CVE taraması `--scan` içinde de `1` döner.
  - `dnf`'te CVE numarası taşımayan güvenlik advisory'leri listelenmez, sayılmaz.
- Amazon Linux'ta depolar kurulu sürüme kilitlidir; `--scan-cve` ve `--fix-cve` bu yüzden
  en son sürüme bakar (`--releasever=latest`). Kilitli hâliyle bekleyen CVE görünmezdi.
- dnf'li sistemlerde erişilemeyen bir depo, `skip_if_unavailable` işaretli olsa bile taramayı
  başarısız yapar: yoksa o deponun advisory'leri haber verilmeden eksik kalırdı.
  `--fix-cve` uyarır ve diğer depolardaki güncellemeleri kurar; onlarda da bir şey yoksa
  "up to date" demek yerine `1` döner.

### Otomatik güvenlik güncellemeleri

`--fix-cve` ancak biri çalıştırırsa işe yarar. Güvenlik güncellemeleri her gün kurulsun diye:

```bash
sudo ./linuxharden.sh --auto-updates on
sudo ./linuxharden.sh --auto-updates off     # "on"un kurduğunu kaldırır
```

- **Ubuntu, Debian**: gerekirse `unattended-upgrades` paketini kurar ve açar. Neyin
  kurulacağını dağıtımın `50unattended-upgrades` dosyası belirler (varsayılan: güvenlik
  güncellemeleri; Debian'da kararlı sürümün ara güncellemeleri de).
- **dnf'li sistemler, openSUSE**: bir systemd timer (`hardenix-updates.timer`, 06:00 artı bir
  saate kadar rastgele gecikme) `--fix-cve` ile aynı güncellemeleri kurar. Bir depoya
  ulaşılamazsa diğerlerinden gelen yamalar yine kurulur, ama çalışma başarısız sayılır.
- `--scan-cve` ve `--scan`, sonunda bunun gerçekten çalışıp çalışmadığını yazar. dnf ve
  zypper'da hata `systemctl --failed` listesinde de görünür.
- Güncelleme, ilgili servisi yeniden başlatabilir. **Makineyi asla yeniden başlatmaz**:
  kernel yaması senin reboot'unu bekler.
- `off`, `unattended-upgrades` paketine ve dağıtımın kendi ayarına dokunmaz; güncellemelerin
  baştan açık geldiği Ubuntu'da açık kalırlar.
- `--apply`, `--unapply` ve `--uninstall` buna dokunmaz.

> Bunu [zamanlı taramayla](#zamanlı-tarama) eşleştirerek sürekli çıkan yeni CVE'leri yakala;
> `--fail-on` / `--min-score` ile CI'da deploy'ları kapıda durdur.

---

## Test Sonuçları

Gerçek VM'de denenen her dağıtımın `--apply` ve `--unapply` öncesi ve sonrası puanları, CVE ve dead-man
sonuçları ve denenmeyenler: [test-results_TR.md](test-results_TR.md).
