# hardenix

[![License: GPL v3](https://img.shields.io/badge/license-GPL%20v3-1a1a1a?style=flat-square&labelColor=1a1a1a&color=8a6f3a)](LICENSE)
[![Built with Claude Code](https://img.shields.io/badge/built%20with-Claude%20Code-1a1a1a?style=flat-square&labelColor=1a1a1a&color=d8b66b)](https://claude.com/claude-code)
[![Status](https://img.shields.io/badge/status-active-1a1a1a?style=flat-square&labelColor=1a1a1a&color=4a9e6b)](https://github.com/murat-akpinar/hardenix)
[![Bash](https://img.shields.io/badge/bash-5.0%2B-1a1a1a?style=flat-square&labelColor=1a1a1a&color=4eaa25&logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/)
[![OpenSCAP](https://img.shields.io/badge/OpenSCAP-1.3%2B-1a1a1a?style=flat-square&labelColor=1a1a1a&color=cc0000)](https://www.open-scap.org)
[![Python](https://img.shields.io/badge/Python-3.8%2B-1a1a1a?style=flat-square&labelColor=1a1a1a&color=3776ab&logo=python&logoColor=white)](https://www.python.org)
[![Distros](https://img.shields.io/badge/distros-9%20supported-1a1a1a?style=flat-square&labelColor=1a1a1a&color=e95420)](https://github.com/murat-akpinar/hardenix/tree/main/profiles)

> English version: [README.md](README.md)

OpenSCAP tabanlı Linux sıkılaştırma **ve güvenlik açığı yönetim** aracı. Tek script,
tek YAML profili ile birbirini tamamlayan üç güvenlik katmanını yönetir:

1. **Uyumluluk sıkılaştırması** — CIS / ANSSI / STIG yapılandırma baseline'ları (`--scan-compliance`, `--apply`).
2. **Güvenlik denetimi** — 0-100 sıkılaştırma endeksi veren Lynis ikinci görüş denetimi (`--scan-lynis`).
3. **Açık yönetimi** — satıcı OVAL feed'lerine karşı bilinen-CVE taraması ve güvenlik
   yaması (`--scan-cve`, `--fix-cve`).

Düz `--scan` tüm read-only katmanları tek seferde çalıştırır.

![Sıkılaştırılmamış bir Ubuntu 24.04'ün durum kutusu: uyumluluk %67,8, Lynis 59/100, 1385 bilinen CVE, başarısız kurallar severity başına bir sütunda](docs/images/scan.png)

*`--scan`'in sonunda bastığı kutu, `--last` ile yeniden yazdırıldı: sıkılaştırmadan önce, kutudan çıktığı gibi bir Ubuntu 24.04.*

**Golden-image akışı** için tasarlandı: boş bir sunucu template'ini sıkılaştır, base
imaja göm, sonra uygulamaları üstüne kur.

## Hızlı başlangıç

```bash
git clone https://github.com/murat-akpinar/hardenix.git && cd hardenix

sudo ./linuxharden.sh --install     # 1. tarama motorlarını kur (bir kez)
sudo ./linuxharden.sh --scan        # 2. şu an neredeyiz?
sudo ./linuxharden.sh --dry-run     # 3. --apply neyi değiştirirdi?
sudo ./linuxharden.sh --apply       # 4. sıkılaştır — önce yedek alır
sudo ./linuxharden.sh --unapply     #    fikrin mi değişti? geri al
```

SSH ile eriştiğin bir makineyi mi sıkılaştırıyorsun? **`--deadman 15`** ekle ki
değişiklikler seni kilitlerse kutu kendini geri alsın — bkz.
[güvenli uzaktan sıkılaştırma](#güvenli-uzaktan-sıkılaştırma-dead-man-switch).

`./linuxharden.sh --help` günlük bayrakları, `--help all` hepsini gösterir;
[parametre listesi](docs/usage_TR.md#parametreler) her birini açıklar.

## Ne yapar

| Katman | Cevapladığı soru | Modlar |
|--------|------------------|--------|
| **Uyumluluk sıkılaştırması** | Bu kutu tanınmış bir baseline'a göre yapılandırılmış mı? | `--apply` · `--unapply` · `--scan-compliance` |
| **Güvenlik denetimi** | İkinci, bağımsız bir motor ne diyor? | `--scan-lynis` |
| **Açık yönetimi** | Kurulu paketlerin hangisinde yayınlanmış CVE var? | `--scan-cve` · `--fix-cve` |

`--scan` üç salt-okunur katmanı tek geçişte çalıştırır ve tek bir duruş kutusuyla
biter. Eksik bir motor çalıştırmayı hataya düşürmek yerine uyarıyla atlanır;
`--min-score` uyumluluk skorunu, `--fail-on` bilinen CVE'leri kapı olarak kullanır.

## Güvenlik

- **Önce yedek, birebir geri alma** — `--unapply` config dosyalarını, servis durumlarını ve kaldırılan paketleri geri getirir.
- **Dead-man switch** — `--deadman <dk>`, erişiminin sürdüğünü `--confirm` ile onaylamazsan kendiliğinden geri alır.
- **Ön kontroller** — hiçbir şey değişmeden önce disk alanına, `/etc`'nin yazılabilirliğine ve paket yöneticisinin boş olduğuna bakar.
- **Kilitlenme uyarıları** — SSH root girişi, `NOPASSWD` sudo ve firewalld sorudan önce kontrol edilir.
- **Çalışan servisler korunur** — etkin web, DNS, e-posta… servisini kaldıracak kurallar hariç tutulabilir.
- **Taramalar ve `--dry-run` salt okunurdur.**

Ayrıntılar: [Katmanlar ne yapar](docs/usage_TR.md#katmanlar-ne-yapar) · [Yedekleme & geri alma](docs/usage_TR.md#yedekleme--geri-alma)

## Desteklenen Dağıtımlar

`--level 2` (varsayılan) sıkı profili, `--level 1` temel profili seçer.
`--level stig`, Ubuntu 22.04/24.04 ve RHEL/Rocky/AlmaLinux 8, 9 ve 10'da DISA STIG'i seçer
([önce bunu okuyun](docs/usage_TR.md#disa-stig)).

| Dağıtım | Level 2 — sıkı (varsayılan) | Level 1 — temel (`--level 1`) | Motor |
|---------|-----------------------------|-------------------------------|-------|
| Ubuntu 22.04 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Ubuntu 24.04 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Debian 12 | ANSSI BP-028 Enhanced | Standard | SSG |
| Debian 13 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| RHEL 8, 9, 10 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Rocky Linux 8, 9, 10 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| AlmaLinux 8, 9, 10 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Amazon Linux 2023 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Fedora | OSPP | Standard | SSG |
| openSUSE Leap 16.0, 16.1 | General Purpose OS (STIG tabanlı) | level 2 ile aynı | SSG |
| Arch Linux | sysctl + SSH hardening + Lynis audit | — | Bash fallback |

> Debian 12, SSG'de CIS profili yokken seçilen ANSSI BP28'i kullanmayı sürdürüyor; Fedora profili OSPP kullanır.
> SSG'de openSUSE Leap 16 için tek profil var ([neleri atlıyor](docs/usage_TR.md#opensuse-leap-16)).
> Burada `--level 2` "sıkı baseline", `--level 1` "hafif baseline" anlamına gelir.

Level 1 çoğu sunucuya uygundur; level 2 regülasyona tabi ortamlar içindir ve bazı
işlevleri kısıtlayabilir ([karşılaştırma](docs/usage_TR.md#sıkılaştırma-seviyeleri)).

## Test sonuçları

Gerçek sanal makinelerde, level 2'de `--apply` öncesi ve sonrası uyum puanı:

| Dağıtım | Önce (%) | Sonra (%) |
|---------|----------|-----------|
| Ubuntu 22.04 | 64.8 | **96.8** |
| Ubuntu 24.04 | 64.3 | **97.3** |
| Debian 12 | 47.1 | **93.4** |
| Debian 13 | 63.7 | **97.0** |
| Rocky Linux 8 / 9 / 10 | 49.7 / 46.0 / 46.2 | **97.0 / 97.3 / 96.8** |
| AlmaLinux 8 / 9 / 10 | 49.9 / 46.6 / 47.1 | **97.0 / 97.0 / 97.3** |
| Amazon Linux 2023 | 46.8 | **95.6** |
| Fedora 45 | 9.6 | **87.7** |
| openSUSE Leap 16.0 / 16.1 | 37.9 / 37.9 | **70.1 / 69.6** |

Tam döngüde makine sıkılaştırılır, yeniden başlatılır, tekrar sıkılaştırılır, geri alınır, bir daha yeniden başlatılır ve
dosyaları ilk hâliyle karşılaştırılır. RHEL ve Arch Linux gerçek makinede denenmedi.
Level 1, STIG, CVE ve dead-man sonuçları: **[docs/test-results_TR.md](docs/test-results_TR.md)**

## Güvenli uzaktan sıkılaştırma (dead-man switch)

SSH ile eriştiğin bir kutuyu sıkılaştırırken, değişiklikler seni kilitlerse kendini
geri alması için dead-man switch'i kur:

```bash
# Uygula, 10 dk içinde onaylamazsan otomatik geri al
sudo ./linuxharden.sh --apply --deadman 10

# Hâlâ giriş yapabiliyor musun? Değişiklikleri koru, geri almayı iptal et:
sudo ./linuxharden.sh --confirm
```

Sayaç ilk düzeltmeden önce kurulur (kurulamazsa apply başlamaz) ve apply bitince baştan
başlar. Reboot'tan sağ çıkar (kapalıyken geçen süre açılışta geri aldırır); bu yüzden betiği
çalıştırdığın yerde bırak. Sayaç beklerken `--deadman`'siz `--apply` reddedilir.

## Otomasyon / CI

```bash
# Etkileşimsiz apply (promptsuz) — örn. Packer/cloud-init build
sudo ./linuxharden.sh --apply --level 2 --yes

# Skor eşiğin altındaysa pipeline'ı kır
sudo ./linuxharden.sh --scan --min-score 90 || echo "baseline altında — deploy durdu"

# Bekleyen high ya da critical CVE varsa pipeline'ı kır
sudo ./linuxharden.sh --scan-cve --fail-on high
```

## Belgeler

| Konu | Yer |
|------|-----|
| Tüm parametreler, çıkış kodları, konsol çıktısı | [Parametreler](docs/usage_TR.md#parametreler) |
| Yedekte ne var, `--unapply` neyi geri getirir | [Yedekleme & geri alma](docs/usage_TR.md#yedekleme--geri-alma) |
| Rapor dosyaları, geçmiş, zamanlı tarama | [Raporlar](docs/usage_TR.md#raporlar) |
| CVE feed'leri, `--fix-cve`, `--fail-on` kuralları | [CVE taraması](docs/usage_TR.md#cve--güvenlik-açığı-taraması) |
| Profil biçimi, hariç tutmalar, hook'lar | [Profil YAML](docs/usage_TR.md#profil-yaml-formatı) |
| Gerçek makinelerdeki sonuçlar | [docs/test-results_TR.md](docs/test-results_TR.md) |
| Betiğin iç yapısı (İngilizce) | [docs/](docs/README.md) |

## Uyarılar

> **Root yetkisi gereklidir.** Script `sudo` ile çalıştırılmalıdır.

- `--apply` SSH ayarlarını ve sistem servislerini değiştirebilir. SSH üzerinden
  sıkılaştırırken **`--apply --deadman <dk>`** kullan ki kilitlenirsen kutu kendini geri alsın.
- `--unapply` sonrası tam geri dönüş için **reboot önerilir**.
- `--uninstall` önce hardening'i geri alır, **sonra** OpenSCAP paketlerini kaldırır.
- Arch Linux'ta SSG desteği olmadığından temel `sysctl` + SSH hardening uygulanır.
- `--dry-run` ve `--scan` / `--scan-cve` sisteme hiçbir şey yazmaz, güvenle kullanılabilir.
