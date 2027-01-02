# Test sonuçları

Konteynerde değil, gerçek sanal makinelerde ölçüldü (KVM, resmî bulut imajları).
İngilizcesi: [test-results.md](test-results.md).

- [Makineler nasıl test ediliyor](#makineler-nasıl-test-ediliyor)
- [Uyum puanları](#uyum-puanları)
- [Yalnız yüksek önemdeki kurallar](#yalnız-yüksek-önemdeki-kurallar)
- [Dead-man switch](#dead-man-switch)
- [CVE tarama ve düzeltme](#cve-tarama-ve-düzeltme)
- [`--unapply` sonrası ne kalıyor](#--unapply-sonrası-ne-kalıyor)
- [Denenmeyenler](#denenmeyenler)

## Makineler nasıl test ediliyor

Her test temiz bir snapshot'tan başlar. Tam döngü şöyle:

1. `--install`, ardından `--scan-compliance` ve `--dry-run`. `/etc` ve `/boot` altındaki dosyaların
   özeti, izni ve sahibi, paket listesi ve servis durumları öncesi ve sonrasıyla karşılaştırılır:
   tarama hiçbir şeyi değiştirmemeli.
2. `--apply --yes`, ardından reboot. Sıkılaştırılmış makinede SSH ve `sudo` çalışmaya devam etmeli.
3. İkinci bir `--apply`; hiçbir şeyi değiştirmemeli.
4. `--unapply` (ya da dead-man switch), bir reboot daha ve 1. adımdaki durumla aynı karşılaştırma.

v1.28.3 öncesindeki testlerin hepsi bütün adımları içermiyordu; aşağıda görülen sonuçlar yazılı.

## Uyum puanları

"Önce" imajın ilk hâli, "Geri alınca" `--unapply` sonrası. L1 `--level 1`, L2 `--level 2`
(varsayılan), STIG `--level stig`. "—" o sayının kaydedilmediğini gösterir.

| Dağıtım | Düzey | Önce | `--apply` sonrası | Geri alınca | Script sürümü |
|---|---|---|---|---|---|
| **Ubuntu 22.04** | L1 | %68.0 | **%97.1** | — | 1.28.0 |
|  | L2 | %64.8 | **%96.8** | %57.6 | 1.28.0 |
|  | STIG | %46.2 | **%95.4** | %33.5 | 1.28.0 |
| **Ubuntu 24.04** | L1 | %67.8 | **%98.0** | %67.4 | 1.28.4 |
|  | L2 | %64.3 | **%97.3** | %57.3 | 1.28.1 |
|  | STIG | %46.2 | **%95.9** | — | 1.22.0 |
| **Debian 12** | L1 | %51.4 | **%86.0** | %59.5 | 1.28.0 |
|  | L2 | %47.3 | **%93.4** | %40.6 | 1.28.7 |
| **Debian 13** | L1 | %66.9 | **%97.9** | — | 1.23.0 |
|  | L2 | %63.7 | **%97.0** | %56.4 | 1.28.2 |
| **Rocky Linux 8.10** | L1 | %59.7 | **%97.7** | %59.8 | 1.24.0 |
|  | L2 | %49.7 | **%97.0** | %49.8 | 1.24.0 |
|  | STIG | %31.9 | **%95.0** | %35.6 | 1.24.0 |
| **Rocky Linux 9.9** | L1 | %57.3 | **%98.1** | %58.4 | 1.20.7 |
|  | L2 | %46.2 | **%97.3** | %47.3 | 1.28.8 |
|  | STIG | %38.0 | **%96.3** | — | 1.22.0 |
| **Rocky Linux 10.3** | L1 | %56.9 | **%97.6** | — | 1.23.0 |
|  | L2 | %46.2 | **%96.8** | — | 1.23.0 |
|  | STIG | %37.4 | **%94.5** | — | 1.23.0 |
| **AlmaLinux 8.10** | L1 | %60.0 | **%97.7** | %59.8 | 1.28.3 |
|  | L2 | %49.9 | **%97.0** | %49.8 | 1.28.3 ¹ |
|  | STIG | %31.7 | **%95.3** | %34.6 | 1.28.3 ¹ |
| **AlmaLinux 9.9** | L1 | %58.1 | **%98.1** | %59.2 | 1.25.1 |
|  | L2 | %46.6 | **%97.0** | %47.8 | 1.25.1 |
|  | STIG | %37.7 | **%95.8** | %44.3 | 1.25.1 |
| **AlmaLinux 10.3** | L1 | %58.3 | **%98.0** | %59.4 | 1.28.3 |
|  | L2 | %47.1 | **%97.3** | %48.4 | 1.28.3 |
|  | STIG | %37.9 | **%95.4** | %44.6 | 1.28.3 |
| **Amazon Linux 2023** | L1 | %58.8 | **%97.5** | %60.9 | 1.24.0 |
|  | L2 | %46.8 | **%95.6** | %48.1 | 1.28.8 |
| **openSUSE Leap 16.0** | L1 = L2 | %37.9 | **%70.1** | %40.6 | 1.28.4 |
| **openSUSE Leap 16.1** | L1 = L2 | %37.9 | **%69.6** | %40.4 | 1.28.8 |

¹ O sürümün son iki düzeltmesinden (SELinux yedeği, `audit-rules`) önceki kodla koştu.

- **Geri alınca puan her zaman ilk puana eşit olmaz.** `--unapply`, sıkılaştırmanın kurduğu paketleri
  (auditd, AIDE, pwquality…) kaldırmaz. Bunlar yeni kuralları devreye sokar; ayarlar eski hâline
  dönse de puan biraz yüksek ya da düşük çıkabilir.
- **Leap %70 civarında kalıyor**, çünkü birçok
  kuralın openSUSE düzeltmesi yok ([ayrıntı](usage_TR.md#opensuse-leap-16)).
- **Debian 12 L1 %86'da kalır**, çünkü profilinde (`standard`) yalnız 43 kural uygulanabiliyor. Beşi ayrı disk bölümü
  istiyor. Altıncısı `service_ntp_enabled` yanlış fail verir: NTP `ntpsec` olarak açık ve çalışıyor, `ntp.service` ise
  yalnız bir takma ad ve kontrol onu izlemiyor (v1.28.7).
- **Debian 12 L2 %93'te kalır**: ayrı disk bölümleri, önyükleyici parolaları, uzak syslog ve üç sudo
  kuralı sunucuya göre karar ister. SSG'de `sysctl_kernel_modules_disabled` düzeltmesi yok; `pam_unix`
  rounds düzeltmesi de başka PAM dosyaları elle değiştirildikten sonra çalışamıyor.
- Leap 16'da L1 ve L2 aynı profili kullanır.
- Puanlar SCAP içeriğinin sürümüne (burada 0.1.82 / 0.1.83) ve imaja göre değişir.
- **Yalnız ed25519 yönetici anahtarı olan AlmaLinux 9'da STIG** %95.3'te kalır (v1.28.10): FIPS kripto
  politikasını yazan üç kural dışarıda bırakılır. v1.28.9'a kadar biri yine uygulanıyor, SSH anahtarı reddediyordu.
- **Aynı makineye RSA anahtarı eklenince** üç kural da uygulanır: politika `FIPS:STIG`, %37.9 → %96.0; reboot sonrası
  RSA anahtarı ve sudo çalışır, apply'ın uyardığı gibi ed25519 reddedilir. İkinci apply `/etc`'de dosya değiştirmedi;
  `--unapply` sonrası var olan hesap satırları aynıydı. Yeniden tarama %44.2: eklenen paketler kalıyor.

## Yalnız yüksek önemdeki kurallar

Düzey 2'de `--apply --only-severity high`, v1.26.0. Puan yalnız bu kuralları sayar.

| Dağıtım | Önce | Sonra |
|---|---|---|
| Ubuntu 24.04 | %71.4 | **%85.7** |
| Debian 13 | %75.0 | **%87.5** |
| Rocky Linux 9 | %81.2 | **%87.5** |
| openSUSE Leap 16.1 | %50.0 | **%66.7** |

Dördünde de dry-run ve ikinci apply bir şey değiştirmedi; `--unapply` `/etc`'yi, servisleri ve
paketleri birebir geri getirdi.

## Dead-man switch

`--confirm` verilmeden süre doldu ve makine kendini geri aldı:

| Dağıtım | Düzey |
|---|---|
| Ubuntu 22.04 | L2, reboot'tan sonra |
| Ubuntu 24.04, Rocky Linux 9, Debian 12 | L2 |
| AlmaLinux 8, AlmaLinux 10 | L1 |
| AlmaLinux 9 | L2 ve fapolicyd çalışırken STIG |
| AlmaLinux 8, 9 ve 10 | STIG, reboot'tan sonra; SELinux dosya etiketi kuralı silindi (v1.28.9) |
| openSUSE Leap 16.0, 16.1 | L1 = L2, sıkılaştırılmış ve yeniden başlatılmış makinede |

## CVE tarama ve düzeltme

İmajın eski paketleri duran makineler, ardından `--fix-cve --yes`:

| Dağıtım | Önce bilinen CVE | Sonra | Not |
|---|---|---|---|
| AlmaLinux 8 | 276 | **0** | 123 paket, reboot sonrası sayıldı |
| AlmaLinux 9 | 21 | **0** | |
| AlmaLinux 10 | 251 | 207 | reboot'tan önce sayıldı, sonrasında tekrarlanmadı |
| Amazon Linux 2023 | 109 | **0** | `openssl`, `curl` ve `libxml2` bilerek eskitildi (v1.28.6) |
| openSUSE Leap 16.0, 16.1 | 252, 109 | **0** | 17 ve 14 paket bilerek eskitildi (v1.28.5); CVE'ler ve her birinin paketleri zypper yamalarıyla aynı |
| Ubuntu 24.04 | 27 | **0** | tespiti denemek için `curl` bilerek eskitildi |

AlmaLinux 8 ve Amazon Linux 2023'te her CVE'nin yanında yazan paket dnf'in kendi listesiyle aynı çıktı (v1.28.6).

CVE sayıları taramanın yapıldığı güne bağlıdır, birebir tekrarlanmaz.

## `if` ve `||` içinde başarısız adımlar (v1.29.10)

Rocky Linux 9 ve Ubuntu 24.04'te L1 apply ve unapply; `--scan` ayrıca Debian 13 ve openSUSE Leap 16.1'de.

- `--scan` Ubuntu 24.04, Debian 13, Leap 16.1 ve Rocky 9'da (Lynis EPEL'den) üç katmanı da çalıştırdı.
- Rocky, `grubby` bilerek bozuldu: `--apply` hiçbir düzeltme yapmadan durdu; servisler, `sshd_config`,
  `login.defs`, grub ve kernel argümanları değişmedi.
- Rocky, eklenen paketlerin sorgusu bilerek bozuldu: `--unapply` eksik diyerek 1 döndü, ardından
  `--unapply --from` 0 ile bitirdi.
- Ubuntu, OVAL feed'i yazılamaz yapıldı: `--scan-cve` 1 döndü, `--scan` CVE katmanını atlanmış gösterdi.
- İkisinde de servisler, config dosyaları ve kernel argümanları apply öncesiyle aynı kaldı.

VM'de denenmedi: `.rpmsave` geri yüklenirken `rpm -qc` hatası (yalnız birim testi).

## Yarıda ölen apply, ardından biten bir apply (v1.29.11)

İkinci apply'dan sonra `/etc/sysctl.d` altına bir dosya eklendi, sonra `--unapply`:

- Rocky Linux 9, ilk apply fix'lerden önce durduruldu (`grubby` bozuk) ya da fix sırasında `kill -9` ile
  öldürüldü: düzeltmeden önce eklenen dosya iki durumda da siliniyordu, düzeltmeden sonra kalıyor.
- Ubuntu 24.04, ilk apply öldürüldü: dosya kaldı, ölen çalıştırmanın kaldırdığı yedi paket geri geldi.
- İkisinde de, öldürme durumunda: apply öncesindeki her paket, açık servis ve config özeti geri geldi.

## Sistem hesaplarının shell ve parola kilidi (v1.29.12)

`--apply --level 1` öncesi iki hesap eklendi: biri shell'li ve parolalı, biri boş parolalı. Düzeltmeden önce
`--unapply` ilkini `/sbin/nologin` ve kilitli parolayla bırakıyordu (Rocky Linux 9).

Düzeltmeden sonra Rocky Linux 9 ve Ubuntu 24.04'te, hem biten (iki kez çalıştırılan) hem `kill -9` ile
öldürülen apply'da: shell ve parola hash'lerinde apply öncesine göre tek fark boş parolaydı; o, uyarıyla
kilitli kalıyor.

## `sugroup` ve `shadow` grup üyeleri (v1.29.13)

`--apply --level 1` öncesi bir deneme hesabı `sugroup` grubuna (Ubuntu'da `shadow` grubuna da) eklendi.
Düzeltmeden önce `--unapply` iki grubu da boş bırakıyordu (Rocky Linux 9, Ubuntu 24.04).

Düzeltmeden sonra ikisinde de, hem biten (iki kez çalıştırılan) hem grup boşaldıktan sonra `kill -9` ile
öldürülen apply'da, `/etc/group` ve `/etc/gshadow` üyeleri apply öncesiyle aynıydı.

## `--unapply` hataları ve kalıntıları (v1.29.14)

Rocky Linux 9 ve Ubuntu 24.04, `config_dirs`'e bir dizin ekleyen `--conf` profiliyle iki kez
`--apply --level 1`; sonra o dizindeki dosya değiştirildi ve `--unapply` `--conf`'suz çalıştırıldı.

- İkisinde de dosya geri geldi.
- Bir servisi disable etmeyi reddeden `systemctl` ile koşu "Revert INCOMPLETE" dedi; sonraki `--unapply --from`
  tamamladı ve enabled servisler apply öncesiyle aynıydı.
- Apply'ın çalışan sistemde değiştirdiği kernel ayarları (Ubuntu'da 16, Rocky'de 14 anahtar) eski değerine döndü.
- Ubuntu: `--unapply`, `update-grub` içinde `kill -9` ile öldürüldü; sonraki koşu `grub.cfg`'yi yeniden üretti ve
  kernel satırları eskisiyle aynıydı.
- Reboot'a kadar kalanlar: Ubuntu'da `apport` yeniden çalışmadı, `kernel.core_pattern` `core` kaldı; Rocky'de
  `firewalld`'nin yüklediği `nf_conntrack` modülü yüklü kaldı.

## Apply'ın durdurduğu servisler (v1.29.15)

Rocky Linux 9 ve Ubuntu 24.04, iki kez `--apply --level 1`, sonra `--unapply`; her enabled birimin çalışma durumu
ve `kernel.core_pattern` apply öncesiyle karşılaştırıldı.

- Apply, Ubuntu'da `apport.service`'i, Rocky'de `rpcbind.service` ve `rpcbind.socket`'i durdurdu.
- `--unapply` bunları yeniden başlattı; `core_pattern` dahil fark kalmadı. `apport`'un v1.29.14'te kapalı kalması
  giderildi.

## Ne geçen ne kalan sonuçlar (v1.29.16)

12 dağıtımda temel `--scan-compliance` (Ubuntu 22.04/24.04, Debian 12/13, Rocky 8/9/10, AlmaLinux 8/9/10,
Amazon Linux 2023, openSUSE Leap 16.1).

- Yalnız Leap 16.1'de vardı: `no_shelllogin_for_systemaccounts` `error` veriyor. Puanı %37,7'den %37,6'ya indi
  (164 geçti, 271 kaldı, 1 doğrulanamadı).
- Leap 16.1'de `--apply --level 1` ve `--unapply`: hata apply sonrasında yok (%69,6), unapply sonrasında geri
  geliyor ve `--scan` kutusunda görünüyor.

## `--unapply` sonrası ne kalıyor

- Sıkılaştırmanın kurduğu paketler ve varsayılan dosyaları. Bu bilerek böyle.
- RHEL ailesinde STIG: `tuned` silinip yeniden kurulduğu için önyükleme satırından `$tuned_params`
  düşüyor. Çekirdek ayarı isteyen bir tuned profili seçilince geri geliyor.
- openSUSE: `grub.cfg` yeniden üretiliyor, sıkılaştırma seçenekleri olmadan.
- Ubuntu 22.04: `chrony` paketi yeniden kurulana kadar maskeli kalıyor.

## Denenmeyenler

- **RHEL 8, 9 ve 10:** abonelikli imaj yok; profiller Rocky ve AlmaLinux ile aynı kodu kullanıyor.
- Masaüstü kurulumlar (GDM), fiziksel makineler.
