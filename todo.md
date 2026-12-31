# hardenix — TODO

Projenin tek planlama dosyası. Eski `todo/plan.md`, `todo/lynis-plan.md`,
`todo/webui-plan.md` ve `todo/TESTING.md` burada birleştirildi.

| Bölüm | İçerik |
|---|---|
| [1. Durum](#1-durum) | Bugün ne var |
| [2. Yapılacaklar](#2-yapılacaklar) | Sıralı iş listesi (P0 → P3) |
| [3. Web UI planı](#3-web-ui-planı-faz-w0w8) | Filo yönetimi, FAZ W0–W8 (başlanmadı) |
| [4. Test prosedürü](#4-test-prosedürü) | Smoke döngüsü + statik kontrol |
| [5. Arşiv](#5-arşiv-tamamlanan-fazlar) | Tamamlanan fazlar ve VM sonuçları |

---

## 1. Durum

Üç katmanlı güvenlik modeli:

| Katman | Mod | Durum |
|---|---|---|
| 1. Compliance hardening (CIS/SCAP) | `--scan-compliance` · `--apply` · `--unapply` | ✅ |
| 1b. İkinci görüş denetimi (Lynis) | `--scan-lynis` | ✅ |
| 2. Açık yönetimi (CVE/OVAL) | `--scan-cve` | ✅ |
| 3. Yama | `--fix-cve` | ✅ |
| 4. Birleşik duruş | `--scan` (üç katman) | ✅ |
| 5. Çalışma-zamanı tespiti (auditd/AIDE/fail2ban) | — | ⬜ P2 |
| 6. Drift + uyarı (zamanlı tarama ✅, bildirim) | `--schedule` · `--unschedule` | 🟡 bildirim en sona bırakıldı |

Ayrıca: 18 distro profili, tailoring + exclusions, hooks, dead-man switch
(`--deadman`/`--confirm`), `--yes`, `--min-score`, backup→apply→verify sözleşmesi,
exact-restore unapply, Arch fallback, backup rotasyonu (`--keep`), SSH lockout uyarısı,
sabit rapor yolu + `--last`, `--refresh-feed`, `--with-epel`, `--version`,
otomatik güncelleme durumu raporu, yabancı profille CVE modlarını reddetme.

> **Kapsam:** hardenix = compliance + açık duruşu aracı. Tam güvenlik yığını değil
> (ağ kontrolü, en az yetki, SIEM, yedek, olay müdahalesi ayrıca gerekir).
> Tamamlayıcılar: Trivy/Grype (container CVE), Vuls/OSV (çoklu sunucu), Wazuh + auditd.

---

## 2. Yapılacaklar

Sıralama **değer / efor** oranına göre. P0 = bir sonraki sürümde yapılmalı.

### P0 — Açık hatalar (2026-12-29)

- [x] **Ubuntu: apply → unapply → apply'da PAM kuralları düzelmiyor** ✅ v1.20.1 — unapply `/etc/pam.d`'yi geri
      alıyor, `pam-auth-update`'in kaydını (`/var/lib/pam`) ve `cac_*` profillerini bırakıyordu; araç eksik satırları
      admin'in silmesi sanıyordu. İkisi de artık yedekte. Debian L2'de aynı turda `pam_pwquality` satırı `pam_unix`'in
      altına ekleniyordu (kural çalışmıyor, skor yine 93.5): `enable_pwquality()`. VM 2026-12-30, temiz disk, apply →
      unapply → apply → apply → unapply: Ubuntu L1 67.8 → 98.0, ikinci apply 98.0 (önce 93.2); Debian L2 46.9 → 93.5,
      ikinci 93.5; `common-*` ilk apply ile birebir, unapply sonrası `/etc/pam.d` ilk hâlinde. Denenmedi: 22.04,
      gerçek parola değiştirme. 1.20.1 öncesi yedekten dönen ya da eski sürümle geri alınmış makinede hata sürer.
- [x] **`--unapply`, kurulu bıraktığı paketin `/etc` dosyalarını siliyordu** ✅ v1.20.2 — dosya, paketin getirdiğiyle
      birebir aynıysa kalıyor (`pkg_pristine()`: dpkg conffile, ucf kaydı, rpm özeti). Yalnız `pkg_owns()` olmazdı:
      Rocky'de `/etc/authselect/*` `authselect-libs`'e ait ama apply'ın yazdığı, silinen profile bağlı dosyalar.
      Apply'ın değiştirdiği paket dosyası eskisi gibi siliniyor (`security/pwquality.conf`). VM 2026-12-30, temiz disk,
      apply → unapply → apply → apply → unapply: Ubuntu L1 67.8 → 98.0 → 67.7 → 98.0 → 98.0 → 67.7; Debian L2 46.9 →
      93.5 → 60.3 → 93.5 → 93.5 → 60.3; Rocky L1 57.3 → 98.1 → 59.5 → 98.1 → 98.1 → 59.5. Rocky'de `sudo` çalışıyor.
      Kapsam dışı: paketin kurulumda ürettiği, kaydı olmayan dosya (Debian `/etc/default/exim4`) yine siliniyor → v1.28.2.
- [x] **`--unapply`, yedek anında hiç olmayan dizindeki sıkılaştırma dosyalarını bırakıyordu** ✅ v1.20.3 — auditd'yi
      apply kurunca `/etc/audit/rules.d/*.rules` (`immutable.rules` dahil) kalıyordu. Dizin artık aynı dosya döngüsünden
      geçiyor; pakete ait dosya, apply değiştirmiş olsa da kalıyor. Yalnız `pkg_pristine()` yetmedi: Ubuntu L2'de
      `auditd.conf` silindi, ikinci apply onu `log_file`'sız yazdı (97.6 → 97.3). VM 2026-12-31, temiz disk, apply →
      unapply → apply → apply → unapply: Ubuntu L2 64.3 → 97.6 → 58.4 → 97.6 → 97.6 → 58.4; Debian L2 46.0 → 93.5 →
      41.7 → 93.5 → 93.5 → 41.7; Rocky L1 57.3 → 98.1 → 58.8 → 98.1 → 98.1 → 58.8. Üç apply kural kural aynı. Unapply
      sonrası puan başlangıcın altında: auditd kurulu kaldığı için denetim kuralları "uygulanamaz"dan "fail"e geçiyor.
- [x] **Unapply sonrası apply'ın kurduğu paketin ayar dosyası özgün hâline dönmüyordu** ✅ v1.20.4 — dosya yedekte
      olamaz: Ubuntu L2'de `auditd.conf` (`disk_full_action = halt`) ve Debian'da `logrotate.conf` sıkılaştırılmış
      kalıyor, `pwquality.conf` siliniyordu. `restore_added_conffiles()` (yalnız apt) `.deb`'i indirip o dosyayı çıkarıyor;
      yeniden kurulum paket betiklerini çalıştırırdı. İndiremezse "Revert INCOMPLETE". VM 2026-12-31, temiz disk, apply →
      unapply → apply → apply → unapply: Ubuntu L2 64.3 → 97.6 → 57.3 → 97.6 → 97.6 → 57.3; Debian L2 46.0 → 93.5 →
      41.4 → 93.5 → 93.5 → 41.4; Rocky L1 57.3 → 98.1 → 58.8 → 98.1 → 98.1 → 58.8. Üç apply kural kural aynı; unapply
      sonrası `dpkg -V` ayar dosyası farkı 0, pass → fail 0. Ağsız durum yalnız fonksiyon düzeyinde denendi.
- [x] **Unapply sonrası Rocky'de `/etc/aide.conf` sıkılaştırılmış kalıyordu** ✅ v1.20.5 — aynı kök neden, rpm tarafı.
      `restore_added_conffiles()` artık dnf/yum'da da çalışıyor; `.rpm`'i `rpm2archive` açıyor (`rpm` paketinin parçası,
      `cpio` gerekmiyor), imzasız paket reddediliyor. VM 2026-12-31, temiz disk, apply → unapply → apply → apply →
      unapply: Rocky L1 57.3 → 98.1 → 58.4 → 98.1 → 98.1 → 58.4; Rocky L2 46.0 → 97.3 → 47.3 → 97.3 → 97.3 → 47.3;
      Ubuntu L2 ve Debian L2 v1.20.4 ile aynı. Üç apply kural kural aynı; unapply sonrası değişmiş ayar dosyaları
      başlangıçtakilerle aynı. İndirme hatası ve imzasız paket yalnız fonksiyon düzeyinde denendi; Fedora denenmedi.
- [x] **KRİTİK: Rocky'de `--unapply` PAM'i bozuyor, giriş kapanıyor.** ✅ v1.11.3
      (`cp -a --remove-destination` + authselect profillerine `/etc/nsswitch.conf`). VM'de
      doğrulandı (2026-12-29, Rocky 9.9): L1 apply 58.4 → 97.7, `system-auth` ve
      `nsswitch.conf` linke döndü; `--confirm` + `--unapply` sonrası ikisi de asıl dosya, yeni
      SSH oturumu + `sudo` çalışıyor. `--confirm`'süz `--deadman 1` de kendiliğinden aynı hâle
      döndü. Ubuntu 24.04 L1: 68.2 → 93.4 → unapply 69.8, giriş çalışıyor. Denenmedi: parolayla
      giriş, reboot sonrası, 1.11.3 öncesi yedekten dönüş (onlarda `nsswitch.conf` yok, link boşa düşebilir).
- [x] **Unapply sonrası boşta link kalıyor** ✅ v1.11.4 — yedekte olmayan boşta linkler config'ler
      geri geldikten sonra siliniyor; authselect profillerine `/etc/dconf` eklendi. Rocky: boşta link 0.
- [x] **`/etc/shadow` geri gelmiyor** ✅ v1.11.4 — yalnız min/max/warn/inactive yedekleniyor
      (`password_aging.txt`, 0600, hash yok), `chage` ile dönüyor. Hesap bitiş tarihi bilerek
      yok: geri almak kapatılmış hesabı açabilir. Boş alanlar ve özel değerler de birebir döndü.
- [x] **Önceden `disabled` olan servis `masked` kalıyor** ✅ v1.11.4 — yalnız yedekte olmayan
      `/dev/null` linkleri siliniyor. `rsync`, `nftables` geri döndü; sonradan kurulan nginx enabled kaldı.
- [x] **İki `--apply` sonrası `--unapply` ilk hâle dönmüyor, `--keep` orijinali siliyor** ✅ v1.11.4 —
      sistem sertleşmişken `latest` taşınmıyor, `applied_level` remediation'dan önce yazılıyor.
      VM: SIGKILL'le yarıda kesilen apply + iki `--keep 1` apply sonrası ilk yedek duruyor, düz
      `--unapply` ilk hâle döndü.
- [x] **Apply'ın yarattığı tekil dosyalar kalıyor** ✅ v1.11.4 — `absent_paths.txt`; pakete ait dosya
      silinmiyor. `cron.allow`, `at.allow` ve Ubuntu'da `/etc/inet-filter.rules` siliniyor.
- [x] **Yedek açılamazsa `--unapply` başarılı görünüyor** ✅ v1.11.4 — config, parola yaşı ya da paket
      dönmezse "Revert INCOMPLETE", exit 1, config'ler dönmediyse durum dosyası kalıyor. VM: kesik
      arşiv ve `chattr +i` dosya ile exit 1, düzeltince ikinci `--unapply` tamamladı.
- [x] **Farklı locale ile unapply yanlış fark üretiyordu** ✅ v1.11.4 (testte bulundu) — `comm` listeleri
      yedekteki sırayla okuyordu: `en_US` yedek + `C` unapply Ubuntu'da 140 paketi boşuna "geri kurdu".
      `only_in()` iki tarafı da `LC_ALL=C` ile sıralıyor; sonrası 7 paket (gerçekten silinenler).
      Son tur (en_US apply → C unapply): iki VM'de dosya hash'leri, izinler, paketler, parola yaşı birebir.
      L1 skor: Rocky 58.4 → 97.7 → 60.3, Ubuntu 68.2 → 93.4 → 68.9. Denenmedi: reboot sonrası, Arch,
      `--uninstall`, 1.11.4 öncesi yedekten dönüş.
- [x] **Yedek arşivi yerel kullanıcılara açıktı** ✅ v1.11.5 — `configs.tar.gz` (SSH host private key'leri,
      `sudoers`) 0644, dizini 0755'ti; VM'de `nobody` host key'i okudu. Yedek dizini artık 0700, eskileri
      de her çalıştırmada kapatılıyor. Eski sürümle apply yapılmış, yerel kullanıcısı olan makinede host key'ler yenilenmeli.
- [x] **`--dry-run` diğer modlarda yok sayılıp işlem gerçekten yapılıyordu** ✅ v1.11.5 — VM'de eski sürümün
      `--unapply --dry-run --yes`'i sistemi geri aldı. Artık hata, exit 1; `--unapply`, `--fix-cve`,
      `--uninstall`, `--install`, `--scan` ile denendi. L1 skor: Rocky 58.4 → 97.7 → 60.3, Ubuntu 69.8 → 92.9 →
      69.8 (Ubuntu turu temiz snapshot'tan değil, önceki unapply'ın üstünden başladı; `/etc`, paket, servis farkı 0).
- [x] **Sonradan kurulan uygulamanın dosyaları unapply'da siliniyordu** ✅ v1.11.6 — unapply artık yalnız
      apply bittiğinde var olan dosyaları siliyor (`files_after.txt`). `pkg_owns()` yerine bu seçildi: elle
      eklenen `sudoers.d` de korunuyor. Rocky + Ubuntu L1, iki apply arasında ve sonrasında eklenen
      dosyalar + nginx unapply'da kaldı; listesiz eski yedek eski davranışta (uyarıyla). VM'ler temiz
      snapshot'tan değil, önceki oturumun unapply'ları üstünden başladı.
- [x] **`/var/log` ve kullanıcı init dosyası izinleri geri dönmüyor:** unapply sonrası
      `permissions_local_var_log` (Ubuntu) ve `file_permission_user_init_files` (iki VM) hâlâ geçiyor
      (2026-12-29 tarama farkı).
      ✅ v1.11.22 (VM turu 2026-12-30): iki kural da unapply sonrası eski hâline döndü. Rocky bulut imajında `/var/log/messages` vb.
      600 → 640 (root:root) kalıyor, çünkü `perms.jsonl`; yalnız sıkılaştırılan izinler geri
      verilir. Eski yedeklerde dosya yok, davranış değişmez. Rotasyonla adı değişen log dönmez.
- [x] **Ubuntu `apport` rc linkleri** (`/etc/rc[2-5].d` S01 → K01) yedek kapsamı dışında; systemd
      durumu birebir döndüğü için etkisi görülmedi.
      ✅ v1.11.23 (VM turu 2026-12-30): rc link farkı 0 (kurulu kalan paketlerinkiler hariç).
- [x] **Dead-man yalnız apply'ın en sonunda kuruluyordu; sayaç reboot'ta kayboluyor, elle unapply'da
      iptal edilmiyor, kilit yoktu** (v1.11.7): `/etc/systemd/system` birimleri (yedek kapsamı dışında),
      remediation'dan önce kurulum (kurulamazsa apply yok), bitişte sayaç sıfırlanır; `RefuseManualStop`
      (`needrestart`); apply/unapply/confirm/uninstall için `flock`; sayaç bekliyorken `--deadman`'siz
      apply reddedilir. VM'de bulundu: `daemon-reload` `OnActiveSec`'i baştan başlatıyor (eski
      `systemd-run --on-active` de) → `OnCalendar` + `Persistent`. Rocky 9.9 + Ubuntu 24.04: smoke
      cycle, SSH koparma, reboot, reload altında son tarih, kilit, `restart` reddi.
      Denenmedi: gerçek `needrestart` kütüphane güncellemesi, saat sıçraması, Arch.
- [x] **SSH kopmasıyla ölen apply loga `END exit 0` yazıyordu** ✅ v1.11.11 — apply/unapply/uninstall
      onaydan sonra HUP/PIPE yok sayıyor, çıktı `tee -p` üzerinden gidiyor; kopmada iş tamamlanıyor.
      Sinyalle ölen koşu loga 128+sinyal yazıyor. Ubuntu 24.04 (tty) + Rocky 9.9 (pipe) L1: apply
      koparıldı → 98.0 / 98.1, `files_after.txt` yazıldı, sonradan eklenen dosya unapply'da kaldı.
      Kopan unapply yalnız Ubuntu'da denendi (Rocky'de istemci kesilmeden bitti); TERM → 143; Rocky'de
      `--deadman 1` geri aldı. Denenmedi: `--uninstall`, Arch.
- [x] **Ctrl-C / TERM `oscap`'i durdurmuyordu** ✅ v1.11.15 — `cleanup()` arka plan işini TERM'leyip
      bekliyor, `oscap_wd()` `exec timeout`. Ubuntu + Rocky: tarama ve remediation'da TERM → 143, `oscap`
      kalmadı; Rocky'de Ctrl-C → 130. Remediation'ı kesmek paket işlemini de keser (bkz. v1.11.16).
- [x] **Yarıda hata veren apply/unapply sonsuza kadar asılı kalıyordu (kilit tutarak)** ✅ v1.11.12 —
      v1.11.11 regresyonu: `set -e` yönlendirmeli komutta çıkınca bash `tee` borusunun kopyasını açık
      tutuyor, `cleanup()` bekliyordu. Root'suz yeniden üretildi (bash 5.3, `rc=124` → `rc=1`).
- [x] **Arch'ta `--apply` onay sormuyordu, `--deadman`'i sessizce yok sayıyordu** ✅ v1.11.13 — Arch yolu
      `apply_guards()` + `confirm()` + SSH kilitlenme uyarısından geçiyor. Ubuntu 24.04'te `--conf profiles/arch.yml`
      ve sahte `pacman` ile: cevapsız → `Aborted`, `--deadman 1` geri aldı. Denenmedi: gerçek Arch.
- [x] **Arch `--unapply` apply'dan sonra eklenen dosyaları siliyordu** ✅ v1.11.14 — Arch yolu `files_after.txt`
      yazmıyordu. Yedeği eski sürümle alınmış kutuda liste yok; `--unapply` uyarıp eskisi gibi siliyor.
- [x] **Yarıda kesilen apply'dan sonra `--unapply` paketleri kuramıyordu** ✅ v1.11.16 — `dpkg` yarım
      kalıyor (`--timeout` watchdog'unda da aynı); unapply önce `dpkg --configure -a` çalıştırıyor.
      Ubuntu 24.04'te bozuk durumda: `INCOMPLETE` → `Revert complete`, `dpkg --audit` boş. dnf: Rocky'de
      TERM sonrası unapply temiz. Yarıda kalan apply `files_after.txt` yazmadığı için unapply sonradan
      eklenen dosyaları hâlâ siliyor.
- [x] **Dead-man geri alması `--conf`'u taşımıyordu** ✅ v1.11.17 — profil arm anında root'a ait
      `deadman.yml`'e kopyalanıyor (orijinal silinse ya da değiştirilse de). Ubuntu 24.04: `--deadman 1`
      kopyayla geri aldı, kopya silindi.
- [x] **GitHub'dan inen SSG doğrulanmıyordu** ✅ v1.11.18 — `https_get()` (python3; her yönlendirmede
      HTTPS) ve `.sha512` şartı, `SSG_FALLBACK_VER` 0.1.83. Ubuntu 24.04'te 0.1.83 indi; HTTP adres,
      HTTP'ye yönlendirme ve bozuk zip reddedildi. Checksum aynı release'den: değiştirilmiş release'i yakalamaz.
- [x] **curl yoksa CVE feed'i HTTP'ye yönlendirilebiliyordu** ✅ v1.11.19 — `wget --https-only` yalnız
      recursive modda etkili; yedek yol artık `https_get()`.
- [x] **`--fix-cve` paket yöneticisi hata verince "system is up to date" diyordu, exit 0** ✅ v1.11.8 —
      yenileme hatası uyarılıyor (apt: `APT::Update::Error-Mode=any`), liste boşsa ya da alınamıyorsa
      exit 1. Rocky 9.9 + Ubuntu 24.04: erişilemeyen proxy, tek bozuk depo, sağlıklı `--yes`.
      Ubuntu'da bozuk depoyla diğer yamalar listeleniyor; Rocky'de `dnf` sorgusu da düştüğü için
      exit 1. Denenmedi: zypper.
- [x] **dnf: reboot bekleyen kernel "güncelleme var" görünüyor:** `updateinfo` çalışan kernel'den yeni
      advisory'leri listeliyor; ikinci `--fix-cve` "Nothing to do" sonrası "Security updates applied"
      diyor (Rocky 9.9; reboot sonrası "up to date"). v1.11.7'de de aynıydı.
      ✅ v1.11.25 (VM turu 2026-12-30, Rocky 9.9): ikinci `--fix-cve` reboot istedi, reboot sonrası "up to date".
- [x] **oscap hatası (exit 1) apply'da "Fixes applied" olarak geçiyordu** ✅ v1.11.9 —
      `oscap_check()` yalnız 0 ve 2'yi başarı sayıyor (tarama, dry-run, CVE, apply'ın üç aşaması);
      sahte `oscap` ile iki VM'de hata yeniden üretildi ve düzeltme görüldü.
- [x] **`--unapply`, başkasının kaldırdığı paketleri de geri kuruyor:** yedekten sonra
      `unattended-upgrades` eski kernel'leri kaldırınca unapply onları yeniden kurdu (908 MB,
      Ubuntu 24.04). Kilit meşgulse de "Revert INCOMPLETE" veriyor.
      ✅ v1.11.24 (VM turu 2026-12-30: apply sonrası elle kaldırılan `tmux` geri gelmedi): `packages_removed.txt`; kurulacak paket
      kalmazsa kilit de sorun çıkarmaz. Eski yedekler eskisi gibi hepsini kurar.
- [x] **Rocky 9.9 L1: `--unapply` sonrası iki kural baseline'a dönmüyor** (paket kaynaklı olanlar
      hariç): `ensure_pam_wheel_group_empty`, `file_permission_user_init_files` fail → pass kalıyor
      (58.4 → 60.3). ✅ v1.11.22 + v1.12.2 (VM turu 2026-12-30): ikisi de `fail`e döndü.
- [x] **`--unapply` `sugroup` grubunu ve kernel argümanlarını bırakıyordu; apply etkin ufw'yi
      kaldırıyordu** (2026-12-30, kod ve SSG 0.1.83 script'i okuması). ✅ v1.12.2 (VM turu 2026-12-30): `sugroup` silindi;
      L2 → reboot → unapply → reboot sonrası `/proc/cmdline` ve `grubby` ilk hâlinde; etkin ufw kuralları durdu. Yarıda öldürülen apply bu kayıtları yazmaz. 22.04'te `check_ufw_active` kimliği
      SSG 0.1.83 datastream'inde var (`check-profiles.py`).
- [x] **Rocky'de `service_firewalld_enabled` hariç değil:** apply kapalı firewalld'u açarsa korunan
      servisler ağdan erişilemeyebilir (varsayım). Karar (2026-12-30, bakımcı devretti): onaydan
      önce uyar, portu otomatik açma. ✅ v1.13.0 (VM turu 2026-12-30): varsayım doğru, apply
      sonrası nginx `active` ama 80 dışarıdan kapalı; uyarı tam bu portları listeledi.
- [x] **İkinci `--apply` değişiklik yapıyordu** ✅ v1.11.10 — oscap tüm kuralları düzeltmeden önce
      değerlendiriyor; ilk geçişin kurduğu paketlerle (aide → postfix, `pam_pwquality`, journal-remote
      soketi) uygulanabilir olan kurallar kalıyordu. Apply artık iki geçiş yapıyor. VM L1: ikinci
      apply'da `/etc`, paket ve servis farkı 0; Ubuntu 68.2 → 98.0 → unapply 69.2, Rocky 58.4 → 98.1
      → 60.3. Denenmedi: ikinci geçişte oscap hatası, `--deadman` ile, SUSE, Debian, Fedora.
- [x] **Çalışan servis koruması dar:** yalnız NFS, autofs, Samba, Apache, nginx. Ubuntu 24.04 L1
      BIND, Dovecot, vsftpd, Squid, OpenLDAP, SNMP, CUPS, dnsmasq için de paket silme kuralı
      içeriyor (SSG 0.1.83). Samba'da da yalnız servis kuralı hariç, `package_samba_removed` değil.
      ✅ v1.11.21 (VM turu 2026-12-30, Ubuntu L1): 11 servis `active` kaldı, 8 port
      dışarıdan açık. Rocky L1 (11 servis korundu): 54.0 → 93.9 →
      unapply 55.9, servis durumu ve paket farkı 0. DHCP sunucusu denenmedi.

- [x] **L2 `sudo`'yu tamamen kapatabiliyordu** ✅ v1.18.0 — kural `NOPASSWD` satırını tümden yoruma alıyor;
      yetkisi yalnız o satırdan gelen hesap (bulut imajları) parolası olsa da root olamıyor, `--unapply` bile
      çalıştırılamıyor. `protect_sudo()`: kimse kalmıyorsa kural hariç, yoksa onaydan önce uyarı. Debian L2'de
      `file_permissions_sudo` (4110) ve `sudo_add_noexec` profilde hariç; unapply bu izni geri almazdı.
      Daha eski sürümle L2 uygulanmış Debian'da konsoldan `chmod 4755 /usr/bin/sudo` gerekir.
- [x] **Debian'da `--scan-cve` 0 CVE gösteriyordu** ✅ v1.18.0 — feed kaynak paket adı veriyor (`expat`), oscap
      kurulu paket adıyla (`libexpat1`) arıyordu. `eval_debian_oval()` kaynak sürümleri `dpkg` ile
      karşılaştırıyor: 0 → 11 CVE, bekleyen `expat` güncellemesiyle aynı; 14 sn. oscap 2 GB RAM'de OOM oluyordu.
      Henüz düzeltmesi olmayan CVE'ler sayılmıyor.
- [x] **Küçükler** ✅ v1.18.0 — `--scan` Lynis üzerinden `/etc/lvm`'ye yedek yazıyordu (LVM geçici kopyaya
      yönlendirildi); unapply apply'ın açtığı timer/socket'leri kapatmıyordu; OOM ile ölen oscap yalnız
      "süre aşımı" deniyordu.
- [x] **Rocky'de unapply sonrası kalan `/etc/kernel/cmdline`** ✅ bilerek kalıyor (kod değişmedi) — `grubby`
      yaratıyor, unapply sıkılaştırma argümanlarını içinden çıkarıyor. Silinirse reboot'tan önce kurulan kernel
      argümanları `/proc/cmdline`'dan alıyor. Rocky VM 2026-12-31, `kernel-install add`: dosya varken ilk
      argümanlar, silinince `audit=1 audit_backlog_limit=8192` geri geldi.
- [x] **ufw açıkken her apply `/etc/inet-filter.rules`'ı yeniden yazıyordu** ✅ v1.20.6 — `set_nftables_loopback_traffic`
      ufw'de olmayan `inet filter` tablosuna kural eklemeye çalışıyor, hep `error` veriyor ve canlı kuralları paket
      sayaçlarıyla dosyaya döküyordu. Etkin ufw'de artık hariç. VM 2026-12-31, temiz disk, ufw açık, L1 apply → apply →
      unapply: Ubuntu ve Debian'da iki apply arasında `/etc` farkı 0, dosya hiç oluşmuyor, ufw kuralı duruyor.
- [ ] **Bilinen küçük artık:** Debian L2 `requiretty` ekliyor: `ssh host sudo …` reddediliyor, `ssh -t` çalışıyor
      (Web UI ve Ansible için engel; hariç tutulsun mu, W4'te karara bağlanacak).

**VM turu 2026-12-30** (v1.17.1 L1: Ubuntu 24.04 + Rocky 9.9; v1.18.0 L2: Ubuntu, Debian 12, Rocky; hepsi
reboot'lu, `--deadman 1` geri alması ve `--fix-cve` dahil). L2 skorları: Ubuntu 65.1 → 97.3 → 70.5,
Rocky 45.8 → 97.3 → 47.8, Debian 46.9 → 93.5 → 60.0. `--diff`, `--keep 1`, `--last`, `history.jsonl` ve `--fail-on` da geçti.
Denenmedi: DHCP sunucusu, Türkçe locale'de `--fail-on`, `--min-score` ile Debian, Fedora VM.

Belgeden doğrulananlar: `is-active` birimlerden biri aktifse 0 döner (systemctl(1));
`update-rc.d disable` S linkini K yapar (update-rc.d(8)); `dnf check-update` güncelleme varsa
100 döner ve `--security` filtresini uygular (dnf 4.14.0 `CheckUpdateCommand`).

### P0 — Güvenlik ağı

Eski FAZ 2'nin artığı; hepsi bitti. Açık güvenlik maddeleri aşağıda, "Açık hatalar"da.

- [x] **Backup rotasyonu — `--keep N` (varsayılan 5).** ✅ v1.4.0. `prune_backups()`
      `latest`'in gösterdiği dizini yaşı ne olursa olsun asla budamıyor (unapply'ın
      kullanacağı yedek o). Linux'ta 10 birim testi + Rocky'de canlı: 3 yedek →
      `--apply --keep 2` → 4 oldu → 2'ye budandı, `latest` hâlâ çözülüyor.
      `--keep 0` hepsini tutar.
- [x] **Backup bütünlük doğrulaması.** ✅ v1.2.1. `create_backup()` artık `tar` çıkışını
      ayırt ediyor (≥2 = ölümcül, 1 = "dosya değişti" uyarısı), arşivi `tar tzf` ile
      geri okuyor ve **arşivlemeyi hedeflediği her yolun listede olduğunu** doğruluyor;
      üçü de başarısızsa `run_apply()` sistem daha hiç değişmeden duruyor.
      Düşünüldüğünden ağırdı: `revert_hardening()` arşivde **olmayan** dosyaları
      siliyor, yani sessizce eksik bir arşiv `--unapply`'ı config öğütücüsüne
      çeviriyordu.
- [x] **`--unapply --from <timestamp>`.** ✅ v1.10.0 — `^[0-9]{8}_[0-9]{6}$` zorunlu
      (path traversal yok), yalnız `--unapply` ile, `latest`'e dokunmuyor; bulunamazsa
      mevcut yedekleri listeliyor. Ubuntu VM: 64.7 → 2× L1 apply (A, B) 92.1 →
      `--unapply --from A` 67.5 (baseline), `latest` hâlâ B. Bugün yalnız `latest` symlink'i okunuyor
      (`latest_backup_dir()`); iki apply üst üste gelmişse ilkine dönmenin tek yolu
      elle symlink oynatmak.
- [x] **SSH lockout uyarısı.** ✅ v1.5.0 — `warn_ssh_lockout()` (arşiv).
- [x] **`--unapply` servis durumunu hiç geri yüklemiyordu.** ✅ v1.10.1. Yedek
      `list-units --state=enabled` ile alınıyordu — o hep boş döner (`services_enabled.txt`
      0 byte), yani 2. invariant fiilen kırıktı. Artık `enabled_services()`
      (`list-unit-files`) + remediation sonrası `services_enabled_after.txt`; unapply
      yalnız hardening'in açtığını kapatıyor, sonradan kurulan uygulamaya dokunmuyor.
      VM: Rocky `bluetooth`, Ubuntu `ufw` geri açıldı, listeler orijinalle birebir;
      sonradan enable edilen servis korundu; after-listesine eklenen servis kapatıldı.
      Bu sürümden önceki yedekler servis durumu taşımıyor.
- [x] **Pre-flight kontrolleri:** ✅ v1.10.0 — `preflight_apply()` (disk = config
      `du` + 200 MiB, `/etc` ve yedek dizini yazılabilir, paket kilidi → exit 1; default
      route yoksa yalnız uyarı). Kilit `--fix-cve`/`--install*`'da ölümcül,
      `--unapply`/`--uninstall`'da uyarı (dead-man revert'i engellenmesin). VM: dpkg
      kilidi tutulurken apply/install exit 1, dry-run 0, unapply uyarıyla geri yükledi;
      Rocky'de çalışan `dnf` apply/fix-cve'yi durdurdu. Disk eşiği VM'de tetiklenmedi.
      Eski not: disk alanı (backup için), `/etc` yazılabilir mi, ağ
      var mı (unapply'ın paket reinstall'ı için). Şu an hepsi iş ortasında patlıyor —
      yarım uygulanmış hardening en kötü durum.
      **Paket yöneticisi kilidi de buraya:** 2026-08-15 testinde 151'de
      `unattended-upgrades` dpkg kilidini tutuyordu; `--install` ham bir
      `E: Could not get lock /var/lib/dpkg/lock-frontend` ile düştü — hardenix
      seviyesinde tek satır mesaj yok. `fuser /var/lib/dpkg/lock-frontend` /
      `dnf` `/var/run/dnf.pid` kontrolü + anlaşılır hata.
- [x] **`oscap` çağrılarında watchdog yok — asılı kalan tarama sonsuza kadar asılı
      kalıyor.** ✅ v1.9.0 — `oscap_wd()` (`timeout -k 30`, `--timeout <dk>`,
      varsayılan 60, `0` = kapalı) altı eval çağrısının hepsinde; aşımda exit 1 +
      faza özel mesaj (değişmedi / kısmen sertleşti / tamamen uygulandı + yedek yolu),
      remediation başladıysa istenen `--deadman` yine kuruluyor. Ubuntu VM'de
      TERM'i yutan sahte oscap ile: tarama 91 sn'de exit 1, apply ortası 110 sn'de
      exit 1 + dead-man kuruldu; gerçek oscap ile smoke cycle 64.7 → 93.4 (L1 doğrulama) → unapply sonrası 66.5.
      Bağlam: 2026-08-15, Ubuntu 24.04.4, oscap **1.3.9**: `--scan --level 1
      --full` çalışırken oscap **deadlock**'a girdi. Ölçülen kanıt: 15 dakika
      boyunca `%CPU 0.1`, `utime/stime` iki örnekleme arasında **birebir aynı**
      (95/23 jiffies), `rchar`/`syscr` **sabit** (372334035 / 174101), ARF dosyası
      hiç oluşmadı, **59 thread'in tamamı** `futex_wait_queue`'da — hiçbiri
      çalışabilir durumda değil. Thread kompozisyonu 19×(`input_handler` +
      `icache_worker` + `common_main`) + 1 `probe_worker`, yani probe icache
      katmanı. `SIGTERM` **yutuldu** (handler çalışamıyor), `SIGKILL` gerekti.
      Sistem sağlıklıydı: `systemctl is-system-running` = running, bekleyen job
      yok, 0 failed unit, dbus ayakta.
      **Bu bir hardenix kusuru değil** — upstream OpenSCAP 1.3.9 probe deadlock'u.
      **Hardenix kusuru şu:** `oscap` çağrılarının hiçbirinde timeout/watchdog yok,
      dolayısıyla `--scan` süresiz asılı kalıyor. Cron/systemd timer altında bu
      kalıcı takılı iş demek. Test harness'ında `timeout 1800` olduğu için kurtuldu.
      Gerekli: `oscap` çağrılarını yapılandırılabilir bir watchdog'a al
      (`--timeout <dk>`, makul varsayılan), aşımda anlaşılır hata + exit 1, ve
      `--apply` ortasında olursa yedeğin durumu net söylensin.

**Test geçidi:** rotasyon eski backup'ları buduyor · bozuk tarball apply'ı durduruyor ·
`--from` doğru backup'ı seçiyor · uzak oturumda lockout uyarısı çıkıyor · disksiz/
oscap'sız ortamda temiz hata · asılı oscap süre aşımında exit 1. → sonraki minor sürüm

### P0 — İşletim ergonomisi

- [x] **`REPORT_DIR` → sabit yol.** ✅ v1.5.0. `/var/lib/linuxharden/reports`,
      `--report-dir <dizin>` ile değiştirilebilir. `--last`'ın ön şartıydı: cwd'ye
      bağlı bir rapor dizini "son taramayı göster" ile birlikte çalışmaz.
- [x] **Dosyaya log** (`/var/log/hardenix/run-<ts>.log`), TTY'den bağımsız. Otomasyondan
      çalışan bir apply'ın ne yaptığına dair bugün kalıcı iz yok.
      ✅ v1.11.0 — `run-<ts>-<pid>.log` (dizin 0700, dosya 0600, en yeni 100): sürüm,
      argümanlar, her `log_*`/section satırı, `confirm()` cevabı, `stat_put` sonuçları,
      çıkış kodu. stdout bilerek `tee`'lenmiyor (`-t 1` davranışı değişirdi). Ubuntu VM:
      `cd / && --scan` rc 0 + rapor + log (compliance 67.5, lynis 67), `--min-score 99`
      rc 2 ve log'da `END exit 2`, `--version` tek satır, log'da ANSI yok.
      v1.11.1: yol `/var/lib/linuxharden/logs` — `/var/log` Ubuntu'da root:syslog 0775,
      orada symlink yarışı üç düzeltmeye rağmen kapanmadı (`set -C` cihaz dosyalarını açıyor).
- [x] **Çıkış kodu sözleşmesi** (0 başarı / 1 hata / 2 eşik altı) + README'de tablo.
      ✅ v1.2.1: her iki README'de ve `docs/script-internals.md`'de tablo var; kullanım
      hataları artık 1 dönüyor (eskiden 0 dönüp CI'da temiz koşu gibi görünüyordu).
- [x] **`--version`** (tek satır, makine-okur). ✅ v1.8.2: yalnız `$SCRIPT_VERSION`,
      banner ve root kontrolünden önce; VM'de root'suz `1.8.2`, tek satır, rc 0. Web UI planının script'e dokunmasına izin
      verilen **tek** istisnası; şimdi eklenirse deploy sürüm tespiti script'i hiç
      açmadan çalışır.

**Test geçidi:** `cd / && linuxharden.sh --scan` rapor üretiyor · log dosyası yazılıyor ·
`--min-score 99` belgelenmiş kodu dönüyor · `--version` tek satır basıyor. ✅ hepsi geçti.

### P1 — Doğrulama ve dayanıklılık

- [x] **L2 apply + reboot turu.** Varsayılan seviye 2, ama ayrıntılı apply kayıtlarının hepsi L1.
      Tur: ✅ VM turu 2026-12-30. L2 apply → reboot → unapply → reboot → karşılaştır.
- [x] **GRUB geri dönmeyebilir.** ✅ v1.12.2, VM turu 2026-12-30.
- [x] **`--unapply` güncel ayarları ezebiliyordu** ✅ v1.19.0 — geri almadan önce config'leri yedek dizinine
      `before_revert_<ts>.tar.gz` olarak kaydediyor; kayıtlı sertleştirme yoksa bir şey değiştirmeden exit 1
      (`--from` ile zorlanır, bekleyen dead-man her zaman geri alır), `--uninstall` o durumda geri almayı atlıyor.
      Kopya alınamazsa soruyor, `--yes` kopyasız devam ediyor. VM 2026-12-30, L1, reboot'suz: Ubuntu 24.04
      67.8 → 98.0, Rocky 9.9 57.3 → 98.1; elle değişiklik kopyada, ikinci unapply reddedildi, `--deadman 1`
      geri aldı. Denenmedi: Debian, Arch, gerçekten dolu disk (sahte `tar` hatasıyla denendi).
- [x] **Rapor saklama sınırı** ✅ v1.12.0 — `prune_reports()`: her türden en yeni 30 çalıştırma, `--keep N`
      ile N (`0` = hepsi). Root'suz sahte dizinde denendi, VM'de denenmedi.
- [x] **Dış metindeki kontrol karakterleri** (feed, paket adı) terminale temizlenmeden gidiyordu ✅ v1.11.26 —
      `strip_ctl()` + Python listelerinde aynı süzgeç, run log dahil. Sahte feed/dnf çıktısıyla root'suz denendi,
      VM'de denenmedi. Kapsam dışı: paket yöneticisinin kendi doğrudan çıktısı (`apt-get`/`dnf` install).
- [x] **`--yes`'siz, stdin'siz `--apply` "Aborted" deyip 0 dönüyordu** ✅ v1.11.20 — EOF'ta hata ve exit 1;
      yazılan "n" hâlâ 0, `echo y |` çalışıyor.

### P1 — Yeni yetenekler

- [x] **Before/after diff raporu.** Hangi kural `fail→pass`, hangisi `pass→fail`. Skorun
      65→93 çıkması *neyin* değiştiğini söylemiyor; "bu makinede ne değişti" sorusunun
      tek cevabı bu. ✅ v1.14.0, VM'de sayılar ARF'lerle aynı: `--diff`, `latest` yedeğindeki
      önceki/sonraki ARF'leri karşılaştırıyor. Root'suz, küçük sahte ARF'lerle denendi; gerçek ARF ile VM'de doğrulandı. İki `--scan` raporunu karşılaştırmak yok: ayrı bir seçenek isterdi.
- [x] **Zamanlı tarama** ✅ v1.20.0 — `--schedule <daily|weekly|OnCalendar>` / `--unschedule`: `hardenix-scan.timer`
      `--scan --yes --format json` çalıştırıyor; `--min-score`/`--fail-on` aktarılıyor, eşik tutmazsa servis
      `failed`. Script ve profilin yalnız root'a açık kopyası çalışıyor, güncellemeden sonra `--schedule` tekrar
      gerekiyor. Unit'ler yedeğe girmiyor. VM 2026-12-30, L1: timer üç VM'de kendiliğinden çalıştı, `--min-score 99`
      → exit 2; Ubuntu 98.0, Rocky 98.1 (sertleşmiş kutuda zamanlı tarama); unapply ne siliyor ne geri getiriyor,
      `--uninstall` siliyor; Debian'da kapalıyken kaçan tarama açılışta yapıldı. Denenmedi: L2, `--fail-on` ile
      zamanlama, Arch, Fedora, openSUSE.
- [x] **`--report-dir` boşluk içeremiyordu** ✅ v1.20.7 — `oscap_eval_args()` argümanları düz metne çeviriyor, beş çağıran
      da boşluktan bölüyordu. Yerine oscap'i kendisi çalıştıran `oscap_eval()` geldi; `--schedule` de artık böyle bir
      dizini kabul ediyor. VM 2026-12-31, L1, `"/var/tmp/my * reports"`: Ubuntu 24.04 ve Rocky 9'da `--scan`,
      `--dry-run`, `--last` ve zamanlanan servis exit 0; TERM oscap'i de durduruyor. Smoke: Ubuntu 67.8 → 98.0 → 67.7,
      Rocky 57.3 → 98.1 → 58.4. Denenmedi: L2, Debian.
- [x] **Trend saklama** — çalıştırma başına `score`, `cve_count`, `lynis_index` tek satır
      JSONL. Web UI'ın zaman çizelgesi zaten bunu istiyor; script tarafında ~10 satır ve
      UI'ı beklemeden değer üretir. ✅ v1.15.0, VM'de doğrulandı: her `--scan*`
      çalıştırması `REPORT_DIR/history.jsonl`'a bir satır ekliyor; ölçülemeyen sayı `null`.
      Root'suz, sahte sayılar ve sahte araçlarla denendi; gerçek tarama VM'de doğrulandı. Arch'ta satır yok.
- [x] **`--min-cvss` / CVE için CI eşiği.** `--scan-cve` bugün her şeyi basıyor;
      "kritik varsa build'i kes" yapılamıyor. ✅ v1.16.0, VM'de doğrulandı:
      `--fail-on <critical|high|medium|low>`, `--scan` ve `--scan-cve`'de eşik aşılınca exit 2;
      tarama eksikse exit 1. CVSS sayısı değil severity, çünkü `dnf updateinfo` yalnız kelime
      veriyor. Severity'si bilinmeyen CVE sayılmıyor, uyarıda sayısı yazıyor; hiçbirininki
      bilinmiyorsa exit 1 (Debian feed'i hep böyle). Root'suz, sahte `dnf` çıktısı ve küçük sahte OVAL sonuçlarıyla, sonra VM'de denendi.
- [x] **dnf5'te (güncel Fedora) `--scan-cve` 0 CVE gösteriyordu** ✅ v1.17.0 — `cves` advisory adı
      sayılıyor; Fedora referansları CVE diye etiketlemediği için `--with-cve` de boş dönüyor. CVE'ler
      artık `updateinfo info --security --json` metninden okunuyor, tanınmayan çıktı exit 1, `--fail-on`
      çalışıyor. VM değil konteyner: Fedora 43 (dnf5 5.2.18) 0 → 38 CVE, Fedora 44 (5.4.10) 0 → 27 CVE,
      15'er advisory; Rocky 9.9'da (dnf4) çıktı aynı. Denenmedi: Fedora VM, `--scan` içindeki kutu.
- [x] **dnf5'te `--fix-cve` güncelleme varken "system is up to date" diyordu** ✅ v1.17.1 — `security`
      advisory adı sayılıyordu; liste artık `updateinfo list --security --updates --json`'dan geliyor, boş
      ya da tanınmayan liste exit 1. Erişilemeyen depo `skip_if_unavailable` olsa da yenileme hatası
      sayılıyor. Reboot uyarısı `dnf needs-restarting` ve `kernel-core`'a bakıyor: `kernel` paketi
      olmayan kutuda yanlış "reboot" çıkıyordu. VM değil konteyner, Fedora 43 (dnf5 5.2.18) + 44 (5.4.10):
      listelendi, `--yes` ile kuruldu, ikinci koşu "up to date"; Rocky 9.9'da (dnf4) komutlar ve çıktı aynı.
      Otomatik güncelleme raporu da dnf5'in timer'ını ve config sırasını okuyor. Denenmedi: Fedora VM,
      gerçek reboot, `services` uyarısı (yalnız sahte exit 1), çalışmış bir timer'ın tarihi.
- [x] **dnf4: `kernel` paketi yoksa `--fix-cve` hep reboot istiyor.** `rpm -q kernel` "not installed"
      yazısını stdout'a basıyor, sürüm sanılıyor (Rocky 9.9 konteynerinde görüldü). ✅ v1.18.0: dnf4 de `kernel-core`'a bakıyor (yalnız kod; konteynerde yeniden denenmedi).
- [x] **`--only-severity high` ile seçici remediation.** Tam apply'ın riskini göze
      alamayan makineler için giriş yolu. ✅ v1.26.0 — L2'de `high` kurallar, önce → sonra: Ubuntu 24.04 (16/510) %71.4 → %85.7,
      Debian 13 (18/544) %75.0 → %87.5, Rocky 9 (19/401) %81.2 → %87.5, Leap 16.1 (31/517) %50.0 → %66.7. Dördünde de dry-run ve
      ikinci apply bir şey değiştirmedi, unapply `/etc`'yi, servisleri ve paketleri birebir geri getirdi.
      Bilinen sınır: Rocky'de `no_empty_passwords`, `medium` olan authselect kuralı olmadan düzelmiyor.
- [x] **Tailoring yazılamazsa apply orijinal profille sürüyordu** ✅ v1.26.0 — hariç tutulan kurallar, sudo ve SSH kilitlenmesini
      önleyenler dahil, uygulanırdı. Artık hata verip duruyor. İki kez yazılmış hariç kuralı da oscap'i durduruyordu; tekrarlar siliniyor.

### P1 — Distro & profil kapsamı

- [ ] **18 profilin gerçek doğrulaması.** Ubuntu 24.04, Rocky 8, 9 ve 10, AlmaLinux 8, 9 ve 10, Debian 12 ve 13, Amazon Linux 2023,
      Leap 16.1, Fedora ve Ubuntu 22.04 (L1, L2, STIG: v1.28.0) VM'de koşturuldu; kalan 5: RHEL 8, 9, 10, Leap 16.0 ve Arch ("yazıldı, denenmedi").
- [x] **AlmaLinux 8, AlmaLinux 10 ve Fedora 45 gerçek VM'de** ✅ v1.28.3 (2026-12-31) — önce → sonra → geri alınca:
      Alma 8.10 L2 %49.9 → %97.0 → %49.8, L1 %60.0 → %97.7 → %59.8, STIG %31.7 → %95.3 → %34.6; Alma 10.3 L2 %47.1 → %97.3 → %48.4,
      L1 %58.3 → %98.0 → %59.4, STIG %37.9 → %95.4 → %44.6; Fedora 45 L2 (OSPP) %9.6 → %87.7 → %11.2, L1 %38.0 → %94.4 → %39.4.
      Tarama, dry-run ve ikinci apply `/etc`'de bir şey değiştirmedi; sıkılaştırılmış hâlde reboot sonrası SSH ve sudo çalıştı; L1'lerde
      dead-man geri aldı; geri alma + reboot sonrası eklenen paketlerin izi kaldı (STIG'de `$tuned_params` da düşüyor, bilinen).
      Alma 8 L2 ve STIG, son iki düzeltmeden önceki kodla koştu. Denenmedi: Fedora 43/44, GDM'li masaüstü.
- [x] **Fedora'da `--unapply` makineyi açılmaz hâle getiriyordu** ✅ v1.28.3 — profil bütün `/etc/selinux`'u yedekliyordu (ötekiler yalnız
      `config`): policy deposu yanlış etiketle dönüyor, `restorecon` onu okuyamıyor, hatası gizleniyor, Fedora 45 reboot'ta donuyordu
      (servisten çalışan geri almada, dead-man de böyle çalışır; elle çalıştırınca denenmedi). Artık yalnız `config`; özel profilde
      `/etc/selinux` yazsa da depo yedeklenmiyor, `restorecon` hatası geri almayı INCOMPLETE yapıyor. Bütün profiller tarandı, tek örnek buydu.
- [x] **Alma 10'da audit kurallarının hiçbiri uygulanmıyordu** ✅ v1.28.3 — audit 4'te `augenrules` ayrı `audit-rules` paketinde, bulut imajında
      yok, SSG kurmuyor → `ensure_audit_rules()`. L2 %80.5 → %97.3. Rocky 10 ve Fedora imajında paket var; RHEL 10 denenmedi (aynı kod).
- [x] **`--fix-cve` 40'tan fazla paket varken sessizce ölebiliyordu** ✅ v1.28.3 — `printf | head -40`, `pipefail` ile exit 141, hiçbir şey
      kurulmuyordu. Alma 8'de 123 pakette yaşandı. Düzeltmeyle aynı VM: 123 paket kuruldu, reboot sonrası 276 → 0 CVE. Bütün `| head`, `| grep -q` ve `awk exit`
      kalıpları tarandı: ötekiler korumalı ya da tek satırlık; Arch denetimindeki (`_chk`) birkaçı duruyor.
- [x] **AlmaLinux 9 gerçek VM'de** ✅ v1.25.1 — Alma 9.9, önce → sonra → geri alınca: L2 %46.6 → %97.0 → %47.8,
      L1 %58.1 → %98.1 → %59.2, STIG %37.7 → %95.8 → %44.3. Tarama, dry-run ve ikinci apply bir şey değiştirmedi; reboot sonrası
      SSH, sudo, auditd ve chrony çalıştı; dead-man L2'de ve fapolicyd açıkken STIG'de geri aldı. Eski paketlerle 21 CVE →
      `--fix-cve` → 0. Kalan iz: eklenen paketler, STIG'de önyükleme satırından düşen `$tuned_params` (EL8'deki gibi).
- [x] **`--unapply` silinen paketin değiştirilmiş ayarını kaybediyordu** ✅ v1.25.1 — yedek listesinde olmayan config, rpm'in bıraktığı
      `.rpmsave`'de kalıyordu: STIG `tuned`'u silince seçili tuned profili gidiyordu → `restore_rpmsave()` (dnf, zypper). Alma 9 VM:
      tuned profili (STIG) ve elle değiştirilmiş vsftpd/squid ayarı (L2) birebir döndü. zypper'da denenmedi.
- [x] **Profil ID'lerini datastream'e karşı önceden doğrula** ✅ (2026-12-31) — `python3 -I scripts/check-profiles.py <ssg-*-ds.xml dizini>`,
      yaklaşık 5 sn. Eksik profil ID'si ya da datastream → exit 1, bilinmeyen hariç kural → uyarı. Dizin: release zip'i (`.sha512` ile
      doğrulanıp açılır) + yalnız dağıtım paketinde olan Rocky 8/9/10 ve Alma 8/10 dosyaları (konteynerde `dnf install scap-security-guide`).
      SSG 0.1.83 (Alma 10 paketi 0.1.82): 17 profil temiz, 0 uyarı; Arch'ta datastream yok. Bozuk ID'li kopya exit 1 verdi.
      SSG sürümü yükseltilirken elle çalıştırılır: CI yok, indirme büyük.
- [x] **STIG profili desteği** ✅ v1.22.0 — `--level stig`: Ubuntu 22.04/24.04, RHEL/Rocky/Alma 9. Diğerlerinde
      başka profile düşmez, exit 1. Leap'e eklenmedi (profili yok). FIPS kripto politikası ed25519
      anahtarını reddediyor, Rocky VM'de SSH kapandı → `protect_ssh_keys()`: RSA/ECDSA anahtarlı yönetici yoksa kural
      hariç. VM: Ubuntu 24.04 %46.2 → %95.9, Rocky 9.9 %38.0 → %96.3 (kripto kuralı hariçken %95.3); ikinci apply
      kalıcı değişiklik yapmadı, unapply + reboot sonrası yalnız eklenen paketlerin izi kaldı. Dead-man, fapolicyd
      açıkken de geri aldı. Denenmedi: RHEL 9, Ubuntu 22.04 (yalnız profil ID'leri SSG 0.1.83'te doğrulandı).
- [x] **`/boot` izinleri `--unapply` sonrası 600 kalıyordu** (`System.map-*`, `grub.cfg`, `grubenv`) ✅ v1.22.2 — `perms.jsonl`
      artık `/boot` dosyalarını da tutuyor.
- [x] **Yeni profiller: Debian 13, RHEL/Rocky/Alma 10** ✅ v1.23.0 — Debian 13 CIS kullanıyor (SSG'de CIS v1.0.0 profili var,
      Debian 12'nin ANSSI seçimi ondan eski). EL10'da `--level stig` de var. VM, önce → sonra: Debian 13 L2 %63.7 → %97.0,
      L1 %66.9 → %97.9; Rocky 10.3 L2 %46.2 → %96.8, L1 %56.9 → %97.6, STIG %37.4 → %94.5. Dry-run ve ikinci apply bir şey
      değiştirmedi, unapply + reboot sonrası eklenen paketlerin izi kaldı. L2'de unapply sonrası puan başlangıcın altında
      kalabiliyor (Debian 13 %56.4): eklenen auditd/pwquality/AIDE yeni kuralları devreye sokuyor.
      Alma 10 konteynerde yalnız tarandı. Denenmedi: RHEL 10'da tarama (UBI'de SCAP paketi yok, yalnız profil seçimi
      görüldü), Alma 10'da apply. Yol boyunca bulunan hatalar: SSG arşivi RAM'deki `/tmp`'ye sığmıyordu (v1.22.1);
      EL10'da `rpm2archive` stdout'a yazdığı için unapply yarım kalıyordu, Debian/Ubuntu'da `/usr/lib/sysctl.d`
      yedeklenmiyordu (v1.22.2).
- [x] **Yedek listesinde olmayan, apply'ın yazdığı yollar** ✅ v1.28.1 — bütün profillerin SSG düzeltmeleri yedek listesiyle karşılaştırıldı.
      Unapply geri almıyordu: `/etc/postfix/main.cf` (16 profil), Debian 12'de `/etc/securetty` ve `/etc/apparmor.d`, ayrıca AIDE, GDM, BIND,
      libuser, `sysconfig/sshd`. Yalnız izni sıkılaşanlar (`crypttab`, `nftables`…) `perms.jsonl`'de. İki kural hariç: EL8 STIG `/etc/*.keytab`'ı
      siliyordu, Debian 12 L2, Leap ve EL9/10 STIG root postasını `change_me@localhost`'a yolluyordu. Unapply, apply'ın kurduğu ufw'nin
      `ufw.conf`'unu da siliyordu → `pkg_generated()`. VM (2026-12-31): Debian 12/13, Ubuntu 22.04/24.04, Rocky 9 L2, Rocky 8 STIG, Leap 16.1.
      Denenmedi: Alma, RHEL, Amazon, Fedora, Rocky 10, GDM'li masaüstü.
- [x] **Unapply, apply'ın kurduğu exim4'ün `/etc/default/exim4` dosyasını siliyordu** ✅ v1.28.2 — exim4 dosyasız da çalışıyor; kaybolan,
      apply'dan sonra oraya yazılan ayardı ve Debian 13'te `dpkg-reconfigure` dosyayı geri getirmiyor → `pkg_generated()`. VM (2026-12-31), L2,
      önce → sonra → geri alınca: Debian 12 %47.1 → %93.4 → %40.5, Debian 13 %63.7 → %97.0 → %56.4. Dosya ve sonradan eklenen satır kaldı,
      dry-run ve ikinci apply `/etc`'de bir şey değiştirmedi. Debian 13'te `ufw.conf` da tam döngüde yerinde kaldı.
- [ ] **Debian 12 CIS'e geçsin mi?** SSG 0.1.83'te `cis_level1/2_server` var. Mevcut makinelerin baseline'ını değiştirir.
- [x] **Yeni profiller: RHEL/Rocky/Alma 8 ve Amazon Linux 2023** ✅ v1.24.0 — EL8'de `--level stig` de var. AL2023'te yok:
      STIG profili yalnız Amazon'un 0.1.80 paketinde, upstream 0.1.83'te bulunmuyor. VM, önce → sonra → geri alınca:
      Rocky 8.10 L2 %49.7 → %97.0 → %49.8, L1 %59.7 → %97.7 → %59.8, STIG %31.9 → %95.0 → %35.6; AL2023 L2 %46.8 → %95.6 →
      %48.7, L1 %58.8 → %97.5 → %60.9. Dry-run ve ikinci apply bir şey değiştirmedi; sıkılaştırılmış hâlde reboot sonrası SSH
      ve sudo çalıştı. Geri almadan sonra eklenen paketlerin izi kaldı. EL8 STIG'de `tuned` silinip geri kurulduğu için
      önyükleme satırından `$tuned_params` düşüyor; çekirdek ayarı isteyen bir tuned profili seçilince geri geliyor.
      Alma 8 konteynerde yalnız tarandı. Denenmedi: RHEL 8, Alma 8'de apply.
      Yol boyunca: EL8'de `python3` yoktu; AL2023'te depolar sürüme kilitli olduğundan geride kalan makine "0 CVE" görünüyordu
      (Ağustos imajında gerçekte 143) → `--releasever=latest`.
- [ ] **Ubuntu 26.04 profili bekliyor:** datastream'i var ama SSG 0.1.83'te içinde hiç profil yok. Ubuntu 20.04 ve Debian 11
      çıkarıldı (destekleri bitti).
- [x] **dnf4'te "Fixing advisories" sayısı yanlıştı** ✅ v1.25.2 — `updateinfo list cves` advisory adını değil referanslarını
      yazıyor: AL2023'te yalnız CVE (sayı 0), Rocky'de RLSA + RHSA (sayı iki katı) → sayı `updateinfo list --security`'den.
      Önce → sonra: AL2023 0 → 2, Rocky 8 ve 9 6 → 3 (`updateinfo info` ile aynı); Fedora 43 (dnf5, konteyner) 6. İkinci sorgu
      bozulunca tarama exit 1. Denenmedi: Alma, RHEL, Rocky 10 (aynı kod).
- [x] **Fedora 44/45'te profil bulunamıyordu** ✅ v1.12.1 — `fedora-40.yml` → `fedora.yml`. Upstream SSG 0.1.83
      `ssg-fedora-ds.xml` içinde `ospp` ve `standard` var. Fedora kutusunda denenmedi (VM yok). Aynı
      datastream'de artık `cis*` profilleri de var; geçilsin mi kararı açık.
- [x] **openSUSE Leap 15 → Leap 16.0 ve 16.1** ✅ v1.25.0 — Leap 15'in desteği bitti, profil ID'leri de SSG'de yoktu; profil silindi.
      SSG'de Leap 16 için tek profil var (`ssg-opensuse16-ds.xml`, STIG tabanlı); `--level 1` de onu kullanıyor. SLE 16 içeriği
      Leap'te tümüyle `notapplicable`. VM (Leap 16.1): %37.9 → %69.5 → geri alınca %41.2 (eklenen paketler yeni kuralları devreye sokuyor); 264 kuralın
      çoğunun openSUSE düzeltmesi yok. İkinci apply bir şey değiştirmedi; reboot sonrası SSH, sudo, auditd ve chrony çalıştı;
      dead-man reboot'tan sonra da geri aldı. Geriye yalnız eklenen paketlerin izi kaldı.
      Yol boyunca bulunanlar: SSG'nin düzeltmeleri `/etc/sudoers`'ı yoktan yaratıp sudo'yu, `systemctl default` çalıştırıp apply'ı,
      yanlış yol yazıp auditd'yi bozuyordu → 9 kural hariç. `/usr/etc` varsayılanları apply'dan önce `/etc`'ye kopyalanıyor.
      SUSE feed'i eski imza anahtarını istediği için hep "0 CVE" çıkıyordu, oscap da 2 GB RAM'e sığmıyordu → `eval_suse_oval()`.
      Denenmedi: Leap 16.0'da apply (konteynerde kurulum ve CVE taraması yapıldı), USB'li fiziksel makine.
- [ ] **Leap 16 için SSG'ye bildirilecek hatalar:** `require_singleuser_auth` tırnak hatası, `sudoers_validate_passwd`'ın
      `/usr/etc/sudoers`'ı yok sayması, `ssh-keysign` yolu. Düzelince profildeki hariç tutmalar kalkar.
- [x] **Rocky'de GitHub'dan SSG indirme yolu çalışamazdı** ✅ v1.25.3 — Rocky 8/9/10 ve Alma 8/10 dosyası upstream zip'te yok;
      araç 200 MB indirip "arşivde yok" diyordu. Artık indirmeden duruyor ve `dnf reinstall` komutunu yazıyor; tarama da kurulu pakette
      işe yaramayan `install` yerine bunu öneriyor (zypper'da `install --force`). Konteyner, dosya silinmişken: Rocky 9 30 sn → 2 sn,
      Alma 8 aynı hata, Alma 9 hâlâ GitHub'dan kuruyor; Leap 16.0'da önerilen komut dosyayı geri getirdi. Denenmedi: Rocky 8 ve 10, Alma 10 (aynı kod).
- [x] **dnf: dağıtım dışı paket uyarısı** ✅ v1.21.0 — `third_party_packages_rpm()`, repo ID'si yerine RPM `Vendor`
      alanına bakıyor. EPEL uyarılmıyor: deposunda 288 güvenlik duyurusu var, Docker'ınki boş (2026-12-31).
      VM: Rocky 9'da `--scan-cve` ve `--scan` 3 Docker paketini yazdı, EPEL'den `htop`'u yazmadı, Docker silinince
      uyarı yok; Ubuntu 24.04'te yerel `.deb` uyarısı duruyor. Alma 9, Fedora 43, UBI 9 konteynerinde yalnız
      fonksiyon denendi, yanlış uyarı yok. Bilinen sınır: EPEL deposu kapatılırsa ondan kalan paketler uyarılmaz.
- [x] **dnf-automatic yolunu gerçek kutuda doğrula** ✅ v1.25.4 — Rocky 8/9/10 VM'de kapalı, yalnız indirme, hiç çalışmamış,
      çalışmış ve bayat (12 gün) dalları denendi. Üç hata çıktı: çalışma hata verse de "on" yazıyordu (`LastTriggerUSec` başlangıçtır),
      durdurulmuş timer "on" görünüyordu, dnf4'te `apply_updates = on` kapalı sayılıyordu. dnf5 dalı Fedora 43 konteynerinde
      sahte `systemctl` ile denendi. Bilinen sınır: "failed" durumu yeniden başlatınca silinir, sonraki çalışmaya kadar görünmez.
      systemd damgayı timer ilk açılınca oluşturur: ilk çalışmadan önce yeniden başlayan makinede açılış günü "last run" görünür (Rocky 9'da görüldü).
- [x] **apt: başarısız unattended-upgrades "on" görünüyor.** ✅ v1.25.5 — Ubuntu 24.04 ve Debian 12 VM'de gerçek dpkg hatasıyla
      doğrulandı: `unattended-upgrades-stamp` hatada da yazılıyor, servis "failed" olmuyor. Artık yalnız başarıda yazılan
      `upgrade-stamp` ile karşılaştırılıyor; durdurulmuş `apt-daily-upgrade.timer` da uyarılıyor. Bilinen sınırlar: elle
      çalıştırma `upgrade-stamp`'i yazmaz, sonraki günlük çalışmaya kadar uyarı çıkar (mesaj bunu söylüyor); kilit, bozuk paket
      ya da indirme hatası hiçbir damga yazmaz, 7 gün sonra "bayat" olarak görünür.

### P2 — Kalite / CI

- [x] **GitHub Actions: `bash -n` + `shellcheck`.** 2026-12-30'da kaldırıldı (bakımcı kararı: CI yok, kontroller
      push'tan önce yerelde). Eski hâli: `.github/workflows/gates.yml`
      — push/PR'da `bash -n` + `shellcheck --severity=warning` + `check-docs.py`.
      CLAUDE.md'deki yerel gate de `--severity=warning`'e çekildi (CI ile aynı). Gate'ler bugün elle çalıştırılıyor;
      "her commit öncesi" pratikte insan disiplinine bağlı. En ucuz kalıcı kazanç.
      v1.8.4'te shellcheck yalnız 6 `note` veriyor (SC1003/2001/2015×3/1091, hepsi
      zararsız) → `--severity=warning` ile bugünden yeşil başlar.
- [x] **Birim testleri** ✅ v1.26.1 (2026-12-31) — `bash scripts/test-units.sh`: `parse_args`, `parse_conf` (bütün
      profiller), tailoring ve exclusion birleştirme, `--min-score` / `--fail-on` kapıları, CVE özetleri. Root istemez, sisteme
      yazmaz; mutasyon yolları VM'de kalır. bats yerine düz bash: yeni bağımlılık gerekmedi.
      İlk çalıştırmada bulunan hata: baştaki sıfır sekizlik okunuyordu; `--min-score 08` ya da `090` her skorda geçiyor,
      `--keep 010` 8 yedek tutuyordu. Sayılar artık `parse_args`'ta düzeltiliyor, 100'den büyük `--min-score` reddediliyor.
- [x] **Docker tabanlı `--scan` matrisi** ✅ v1.26.2 (2026-12-31) — `bash scripts/test-containers.sh [imaj...]`: profil başına temiz
      konteynerde `--install`, her seviyede `--scan-compliance`, `--scan-cve`; taramaların dosya değiştirmediğini de denetler.
      14 imaj, üçü aynı anda, yaklaşık 10 dk. RHEL (UBI'de SCAP paketi yok) ve Arch atlanır, adları yazılır. Eski imajlarda CVE
      görünüyor: Debian 12 55, Debian 13 79, Ubuntu 24.04 96, AL2023 169. Leap'in 0 CVE'si eski imajla denenmedi.
      Bulunan ve düzeltilen hatalar:
      Ubuntu'da `universe` denetimi yeni depo biçimini (deb822) tanımıyordu, `add-apt-repository` olmayan küçük kurulumda `--install`
      duruyordu; 22.04 profilindeki `openscap-utils` paketi 22.04'te yok; oscap ilk taramada boş rpm veritabanı yaratıyordu
      (Debian 12, Ubuntu 24.04), artık `--install` yaratıyor. Bilinen sınır: aracı `--install`'sız kuran makinede ilk tarama yine yaratır.
- [x] **Ubuntu 22.04'te `--apply`** ✅ v1.28.0 — depodaki oscap 1.2.17 `--remediate`'i de sorunsuz yapıyor; sürüm engeli kalktı.
      VM (2026-12-31), önce → sonra: L1 %68.0 → %97.1, L2 %64.8 → %96.8, STIG %46.2 → %95.4. Tarama ve dry-run bir şey yazmadı,
      ikinci apply dosya, izin ya da paket değiştirmedi. Reboot sonrası anahtarla ve parolayla SSH, sudo ve parola değiştirme çalıştı
      (zayıf parola reddedildi); dead-man L2'yi reboot'tan sonra geri aldı. Unapply hiçbir kuralı pass → fail yapmadı; puan L2'de
      %57.6'ya, STIG'de %33.5'e iniyor, çünkü kurulu kalan auditd/pwquality yeni kuralları devreye sokuyor. Bulunan hata: 22.04 profilinin
      yedek listesinde `/etc/inet-filter.rules` yoktu, unapply bırakıyordu. Bilinen: STIG ayarsız `sssd` açtığı için servis `failed` görünür;
      unapply sonrası `chrony` maskeli kalır (paketi kaldıran apt koyuyor, paket geri kurulunca kalkar).
- [x] **`tmp/*.sh` temizliği.** ✅ Repoda `tmp/` dizini artık yok (2026-12-04 kontrol).
- [x] **Bilinen kozmetik hata:** `revert_hardening()`'de `xargs -I{} log_info` shell
      fonksiyonunu çağıramıyor → "sysctl reloaded" yerine stderr'e xargs hatası düşüyor.
      ✅ v1.2.1: sayım değişkene alınıp `log_info` doğrudan çağrılıyor.

### P2 — Ek hardening modülleri

SSG'nin kapsamadığı veya kasten dışladığımız yerler. Her biri bağımsız ve
apply/unapply sözleşmesine uymak zorunda (bu yüzden ucuz değiller):

- [ ] **Firewall sihirbazı** — önce SSH portunu aç, sonra default-deny (ufw/nftables/
      firewalld). Firewall kuralları profillerde bilinçli olarak `exclusions` içinde;
      yani hardening sonrası makinede firewall politikası **yok**. En büyük kapsam
      boşluğu, en yüksek kilitlenme riski → dead-man switch zorunlu.
- [x] **Otomatik güvenlik güncellemeleri** ✅ v1.27.0 (2026-12-31) — `--auto-updates on|off`. apt: `unattended-upgrades`;
      dnf ve zypper: `hardenix-updates.timer`. `dnf-automatic` seçilmedi: varsayılanı bütün güncellemeleri kurar, Amazon
      Linux'ta kilitli depoda bir şey bulamaz, zypper'da karşılığı yok. VM: Ubuntu 24.04, Rocky 9, Amazon Linux, Leap 16.1'de
      eski sürüme düşürülen paket güncellendi; `off` sonrası `/etc` eski hâlinde; apply/unapply açık olanı silmiyor, kapatılanı
      geri getirmiyor. dnf5 yalnız Fedora 43 konteynerinde (timer'sız) denendi.
      Bu sırada bulunan hata: Amazon Linux'ta `skip_if_unavailable=True` geldiği için erişilemeyen depoda `--fix-cve` "güncel",
      `--scan-cve` 0 CVE diyordu; artık ikisi de 1 ile biter.
      Bilinen sınır: dnf/zypper'da elle başlatılan çalışma "last run" sayılmaz, ilk timer çalışmasına kadar "never run" yazar.
- [ ] **fail2ban + sshd jail**, **AIDE init + zamanlı kontrol**, **mount sıkılaştırma**
      (`/tmp`, `/var/tmp`, `/dev/shm`), **kernel modül kara listesi**, **login banner /
      MOTD**, **core dump/ptrace kısıtları**, **NTP**, **uzak log**.
      ⚠ Çoğu SSG kurallarıyla örtüşüyor — eklemeden önce "SSG bunu zaten yapıyor mu"
      kontrolü şart, yoksa iki kaynaklı çakışma.

### P3 — Kasıtlı yapılmayanlar

- **Web UI** → bölüm 3. Script tarafındaki P0 maddeleri (sabit rapor yolu, `--version`,
  çıkış kodları) bitmeden başlanırsa UI onların etrafında yamalanır.
- **Container/imaj taraması, SIEM entegrasyonu, ajan mimarisi** — hardenix'in kapsamı
  değil; tamamlayıcı araçlar listesi bölüm 1'de.
- **Script'i modüllere bölmek** (ve başka dile — Rust/Python — yeniden yazmak).
  ~3400 satır tek dosya rahatsız edici, ama tek-dosya
  dağıtım modeli aracın en güçlü yanı; bölmek dağıtımı bozar, karşılığında hiçbir
  kullanıcı sorununu çözmez.
- **`--apply` + `--fix-cve` birleşimi** — revert sözleşmesi gereği ayrı kalırlar.
- **Lynis'i vendor'lamak** — her zaman paket yöneticisi. `--min-index` (Lynis eşiği) de
  yok; ihtiyaç doğarsa ayrı küçük faz.

### En sona bırakılanlar (bakımcı kararı, 2026-12-31)

Bildirim ve benzeri ekler, diğer maddeler bitince ele alınacak.

- [ ] **Zamanlı tarama bildirimi** — e-posta/webhook. Bugün yalnız `systemctl --failed`, journal ve `history.jsonl` var.

### Önerilen sıra (2026-12-31 güncel)

1. **Açık hatalar** (aşağıda) — önce `--unapply` ve dead-man, sonra gerisi.
2. **Saf fonksiyon + sahte dizin testleri** → bu hataların regresyon testi olarak başlar.
3. Diff raporu + zamanlı tarama + trend → "tek seferlik araç"tan "sürekli duruş"a.
4. Profil güncelliği + dnf tarafı açıkları.
5. Firewall modülü ve Web UI en sona; ikisi de yukarıdaki tabana yaslanıyor.
6. Bildirim ve benzeri ekler hepsinden sonra.

---

## 3. Web UI planı (FAZ W0–W8)

**Durum: başlanmadı. Tasarım kararları bağlayıcı.** Mimari doküman:
[`docs/fleet-webui.md`](docs/fleet-webui.md).

**Hedef:** cihaz envanteri tutan, SSH ile `linuxharden.sh`'i `/opt/hardenix`'e dağıtan ve
toplu `--install`/`--scan`/`--scan-cve`/`--fix-cve`/`--apply`/`--unapply` çalıştırıp
sonuçları merkezde toplayan çok kullanıcılı web UI.

**Stack:** FastAPI + Celery + PostgreSQL 16 + Redis 7, Docker Compose. Python 3.11+,
SQLAlchemy 2 + Alembic, paramiko, cryptography (Fernet), Jinja2 + htmx (vendored — CDN
yok), passlib[argon2], pytest + httpx.

**Ölçek hedefi:** bugün 10-20 cihaz, hedef 1000 — mimari değişmeden worker sayısı
artırılarak (`docker compose up --scale worker=4`).

### Onaylanmış tasarım kararları

1. **Celery + Redis + Postgres** mimarisi (1000 cihaz hedefi için).
2. **Karışık SSH auth** (anahtar VEYA parola, cihaz başına credential referansı) +
   filoyu tek yönetim anahtarına yakınsatan **key-rollout** iş tipi.
3. **RBAC:** `viewer` (görüntüleme) / `operator` (ping, deploy, install, scan, scan-cve) /
   `admin` (apply, unapply, fix-cve, key-rollout, kullanıcı+credential yönetimi).
4. **Ölçekleme disiplinleri baştan:** raporlar diske (DB'ye değil) + retention; iki
   kuyruk (`interactive` + `bulk`); tüm listeler sunucu tarafı sayfalı; dashboard SQL
   agregasyonla; canlı iş takibi sayaç özetiyle; **toplu confirm**.
5. **Apply güvenliği:** UI'dan `--apply` her zaman `--deadman <N>` ile gider (varsayılan
   30 dk, kapatılamaz); tekil + toplu "Confirm" akışı `--confirm` gönderir.
6. `jobs.schedule` alanı şemada rezerve (v2'de Celery Beat).
7. **Lynis:** script'te `--scan-lynis` var (v1.2.0) → FAZ W5'teki Lynis işi kendi kurulum
   akışını kurmaz, `--scan-lynis --yes` çağırıp `reports/lynis_*.dat` çeker.
8. **Zafiyet görünürlüğü v1'de:** zafiyetli makine listesi (severity filtreli) + cihaz ve
   filo bazında skor/CVE zaman çizelgesi.

### Global kısıtlar

- **Script'e dokunulmaz** (tek istisna: makine-okur `--version` — bkz. P0).
- Uzak dizin `/opt/hardenix` (root:root, 700); raporlar `/var/lib/linuxharden/reports/`
  (v1.5.0'dan beri sabit yol).
- Çalıştırma kalıbı: `cd /opt/hardenix && sudo -n bash linuxharden.sh <MOD> --yes ...`
  (SSH kullanıcısı root değilse NOPASSWD sudo şart — README'ye yaz).
- Sırlar **Fernet** ile şifreli; master key `HARDENIX_MASTER_KEY` env'den. DB dump'ı tek
  başına sır içermez. Host key politikası **TOFU**.
- Timeout (sn): connect 15 · ping 30 · deploy 120 · install 900 · scan/scan-cve/fix-cve
  1800 · apply 3600 · unapply 1800. Retry: yalnız bağlantı hatasında 1 kez (60 sn sonra).
- Retention: cihaz başına son **10** rapor. Sayfalama: 50 satır. UI dili İngilizce.
- Her faz sonunda `pytest` yeşil + faz test geçidi + commit. Akış: test yaz → kızart →
  implement → yeşert.

### Dizin yapısı

```
webui/
├── docker-compose.yml        # api + worker + postgres + redis
├── Dockerfile · .env.example · requirements.txt · alembic/
├── app/
│   ├── main.py config.py db.py models.py crypto.py auth.py
│   ├── routes/  dashboard.py devices.py jobs.py users.py api.py
│   ├── templates/           # Jinja2, base.html + sayfalar
│   └── static/              # htmx.min.js (vendored), app.css
├── worker/  celery_app.py ssh.py tasks.py parsers.py
├── reports/                 # reports/<device_id>/ (volume)
└── tests/   conftest.py test_{crypto,auth,devices,parsers,jobs,ssh_integration}.py
```

### Veri modeli

```
users        (id, username UQ, password_hash, role ENUM[admin,operator,viewer],
              is_active, created_at)
credentials  (id, name UQ, kind ENUM[ssh_key,password], username,
              secret_enc BYTEA, created_at)
devices      (id, name UQ, host, port=22, credential_id FK, tags JSONB,
              os_name, os_version, status ENUM[unknown,reachable,unreachable],
              hardenix_version, hardening_state, host_key, last_seen, notes, created_at)
jobs         (id, kind ENUM[ping,deploy,install,scan,scan_cve,fix_cve,apply,unapply,
              confirm,key_rollout,lynis_audit], params JSONB, created_by FK,
              status ENUM[queued,running,done], schedule NULL, created_at)
job_targets  (id, job_id FK, device_id FK, status ENUM[queued,running,success,failed,
              skipped], exit_code, log TEXT, started_at, finished_at)
scan_results (id, device_id FK, job_target_id FK, kind ENUM[compliance,cve,lynis],
              score NUMERIC, rules_pass, rules_fail,
              cve_critical, cve_high, cve_medium, cve_low,
              lynis_warnings, lynis_suggestions, report_json JSONB, html_path, created_at)
              # score: compliance % | cve'de NULL | lynis hardening index (0-100)
audit_log    (id, user_id FK, action, detail JSONB, created_at)

Index: job_targets(job_id,status) · scan_results(device_id,created_at DESC) · devices(name)
```

### Fazlar

- [ ] **W0 — İskelet + Compose.** `webui/` iskeleti (api, worker, postgres:16, redis:7,
      healthcheck, `reports/` volume), `config.py` (pydantic-settings), `main.py` +
      `GET /healthz`, Alembic baseline, `tests/conftest.py`.
      **Geçit:** `docker compose up -d` → `/healthz` 200; pytest yeşil.
      → `feat(webui): scaffold FastAPI+Celery compose stack`
- [ ] **W1 — Auth + RBAC.** `users` + migration + startup admin seed; argon2,
      signed-cookie session, `require_role()`; login/logout + kullanıcı yönetimi;
      `audit_log` + `audit()` helper.
      **Geçit:** anonim=302, viewer→admin sayfası=403; pytest yeşil.
      → `feat(webui): auth, roles, audit log`
- [ ] **W2 — Envanter + şifreli credential.** `crypto.py` (Fernet round-trip testi);
      `credentials` + `devices`; credential CRUD (sır asla geri gösterilmez); device CRUD
      + sayfalı liste + filtre; **CSV import** (`name,host,port,credential_name,tags`,
      hatalı satır raporlanır, geçerliler işlenir).
      **Geçit:** `SELECT secret_enc` okunamaz. → `feat(webui): inventory + encrypted credentials`
- [ ] **W3 — İş altyapısı + ping.** 2 kuyruk, `acks_late`, `prefetch_multiplier=1`,
      tip bazlı `time_limit`; `jobs`/`job_targets`; `ssh.py` (TOFU connect, run,
      sftp_push/pull); `tasks.run_job_target()` tek giriş noktası; ping işi
      (`/etc/os-release` → envanter); iş sihirbazı + sayaç özetli detay (htmx 2 sn poll).
      **Geçit:** test sshd konteynerlerine toplu ping uçtan uca yeşil.
      → `feat(webui): job engine + ping`
- [ ] **W4 — Deploy + install.** Deploy: `/opt/hardenix` (700) → SFTP push
      (`linuxharden.sh` + `profiles/*.yml`) → uzakta `sha256sum` doğrulama →
      `hardenix_version` envantere. Install: `--install --yes` (timeout 900).
      **Geçit:** hash doğru; install log üretiyor, başarısızlık `failed` raporlanıyor.
      → `feat(webui): deploy + install jobs`
- [ ] **W5 — Scan + sonuç toplama.** `parsers.py` (scan JSON, CVE çıktısı, lynis `.dat`);
      scan / scan-cve / fix-cve (→ otomatik scan-cve zinciri) / lynis işleri; rapor pull +
      retention 10; **zafiyetli makine listesi** (CVE sütunları + filtre, dashboard'da en
      riskli 10); **zaman çizelgesi** (inline SVG, CDN yok); cihaz detayı (son 20 sonuç,
      HTML rapor `FileResponse`); dashboard SQL agregasyonla.
      **Geçit:** deploy→install→scan uçtan uca; iki tarama sonrası trend 2 nokta.
      → `feat(webui): scan collection + lynis + vulnerability views + trends`
- [ ] **W6 — Apply/unapply + deadman/confirm.** Apply (admin): `level`, `deadman_min`
      (varsayılan 30, kapatılamaz), sihirbazda yazılı onay ("APPLY") + audit; confirm
      akışı + **toplu confirm**; ops. `auto_confirm_min_score`; unapply (admin);
      `hardening_state` envanterde.
      **Geçit:** VM'de (konteyner değil) deadman 5 → geri aldı; ikinci apply → UI'dan
      confirm → kalıcı. → `feat(webui): apply/unapply with deadman+confirm`
- [ ] **W7 — Key rollout + cilalar.** Parolalı credential ile bağlan → yönetim public
      key'i `authorized_keys`'e (idempotent) → cihazı anahtarlı credential'a çevir →
      doğrulama ping'i; audit log ekranı; toplu etiketleme; "etikete göre seç".
      **Geçit:** rollout sonrası cihaz anahtarla erişiliyor. → `feat(webui): key rollout + audit UI`
- [ ] **W8 — Ölçek doğrulama + dokümantasyon.** 100 sshd konteyneri → 1000 hedefli iş;
      `--scale worker=4` ile ~4× iyileşme; ayar dokümantasyonu (worker/konkurens formülü,
      timeout, retention); `webui/README.md` (kurulum, .env, ilk admin, NOPASSWD sudo,
      HTTPS reverse proxy); ana README'lere "Fleet Web UI" bölümü.
      **Geçit:** yük testi hatasız; sıfırdan kurulum dokümanla tekrarlanabilir.
      → `feat(webui): scale validation + docs`

### Web UI v2 backlog

Zamanlanmış tarama (Celery Beat — `jobs.schedule` hazır) · e-posta/webhook bildirimi ·
5000+ cihaz / NAT arkası için pull-agent modu · LDAP/SSO.

**Notlar:** repo kökü worker'a **read-only** mount edilir → "script güncelle" işi =
yeniden deploy. Parola tabanlı SSH'ta paramiko `password=` kullanır, `sshpass` gerekmez.

---

## 4. Test prosedürü

Davranış doğrulaması **snapshot'a dönülebilir VM**
gerektirir.

### Statik kontrol (her commit öncesi — sert geçit)

```sh
bash -n linuxharden.sh        # syntax — zorunlu
shellcheck --severity=warning linuxharden.sh scripts/*.sh  # lint
python3 scripts/check-docs.py # doküman linkleri
bash scripts/test-units.sh    # birim testleri (~3 sn, root gerekmez)
```

Kurulum, tarama ya da profil değiştiyse ayrıca `bash scripts/test-containers.sh` (docker, yaklaşık 10 dk; imaj adı verilirse yalnız o).

### Test ortamı

- **Yerel VM'ler (2026-12-30):** Ubuntu 24.04, Debian 12, Rocky 9; adresler, açma ve sıfırlama komutları
  yerelde, `CLAUDE.md` § Test VMs (repoda değil). L2 baseline: Ubuntu 65.1, Debian 46.9, Rocky 45.8. Eski VM'ler kapalı; aşağıdaki sayılar onlara ait.
- Ubuntu 24.04 VM (`192.168.1.151`). **Pristine baseline: %65.2** (L2, 242 pass / 129 fail);
  2026-12-04 snapshot'ında %64.7 (240 / 131).
- Rocky 9.9 VM (`192.168.1.190`). 2026-12-04 snapshot'ında L2 **%46.9** (172 / 195);
  Lynis için EPEL gerekir (`--install --with-epel`).
- İkisi de SSH key + parolasız sudo, temiz snapshot'lı.
- Kurulum: `git clone -b <branch> ... && sudo bash linuxharden.sh --install`

### Smoke döngüsü (her faz)

```sh
sudo bash linuxharden.sh --scan                   # baseline (~%65.2)
sudo bash linuxharden.sh --dry-run                # ne değişecek (uygulamaz)
sudo bash linuxharden.sh --apply --level 1 --yes  # uygula (yedek alır)
sudo bash linuxharden.sh --scan                   # skor yükselmeli (~%93)
sudo bash linuxharden.sh --unapply --yes          # geri al
sudo bash linuxharden.sh --scan                   # baseline'a dönmeli (~%65-67)
sudo bash linuxharden.sh --scan-lynis             # hardening index üretmeli
sudo bash linuxharden.sh --scan                   # 3 katman: compliance + lynis + cve
```

Uzaktan (SSH) apply/unapply, oturum kopsa da tamamlansın diye **nohup + remote poll** ile:

```sh
sudo bash -c 'nohup bash linuxharden.sh --apply --level 1 --yes >/tmp/a.log 2>&1 &'
# sonra /tmp/a.log poll edilir; süreç bitince skor kontrol edilir
```

### Notlar

- Test sonrası kutuyu temiz bırak: kurulan servisleri purge et, hardening uygulandıysa
  `--unapply` (ya da snapshot'a dön).
- `detect_active_services()` etkileşimsiz modda (pipe/SSH) servis kurallarını **otomatik**
  hariç tutar; TTY'de kullanıcıya sorar. Her yeni prompt `--yes`'i onurlandırmalı.

---

## 5. Arşiv (tamamlanan fazlar)

### Script yol haritası — FAZ 0–6 ✅

| Faz | İş | Sonuç |
|---|---|---|
| 0 | Baseline + test prosedürü | %65.2 referans sabitlendi |
| 1 | Apache/nginx + DB servis koruması | nginx aktifken 2 kural otomatik hariç |
| 2 | Genişletilmiş backup kapsamı | clean apply→unapply 70.4% → 67.0% (kalan ~2 kural, unapply'ın kasıtlı tuttuğu aide/pwquality paketlerinden) |
| 3 | Dead-man switch (`--deadman`/`--confirm`) | deadman 1 → otomatik geri alındı; confirm → timer iptal |
| 4 | `--yes` / `--min-score` | prompt'suz çalışıyor, eşik altında non-zero |
| 5 | `--scan-cve` (OVAL/USN) | curl düşürülünce 8 USN / 27 CVE yakalandı; python3 ile bz2 decompress |
| 6 | `--fix-cve` | curl düşür → fix-cve → scan-cve 0. Döngü tam |

> FAZ 2'nin diğer maddeleri (SSH lockout, pre-flight, backup bütünlüğü, `--keep`,
> `--from`) sonradan bitti → bölüm 2, P0.

### Lynis entegrasyonu — v1.2.0 ✅ (2026-07-07)

`--install` ailesi (varsayılan openscap + lynis; `--install-openscap` / `--install-lynis`
tekli), `--scan-lynis`, `--scan` birleşik duruş taramasına dönüştü, `--scan-compliance`
eski davranışı koruyor, `--uninstall` lynis'i de kaldırıyor. Mutasyon modları
değişmedi. Arch: `--scan` = basic check + Lynis.

**VM geçidi sonuçları:**

- **Ubuntu 24.04.4** (temiz kutu): install → scan-lynis (index 58/100) → birleşik scan
  (65.5% / 58 / 340 CVE) → `--min-score 99`: exit 2 + üç katman koştu → scan-compliance
  izole → lynis'siz scan: skip uyarısı → install-lynis → stale-report koruması exit 1 →
  dry-run → apply L1: 68.5% → **93.4%**, deadman 15 dk armed → confirm: timer iptal,
  exit 0 → unapply: **%67.0** (tarihsel değerle birebir) → uninstall temiz.
- **Rocky 9.8:** EPEL'siz install → lynis uyarı + EPEL ipucu + exit 0 ✓ → epel-release +
  install-lynis → lynis 3.1.7 ✓ → birleşik scan (47.1% / 66 / dnf errata) ✓ →
  `--confirm` (deadman yokken) exit 0 ✓.
- **Geçitte yakalanan:** Windows checkout'tan deploy'da CRLF → `.gitattributes` ile
  `*.sh`/`*.yml` `eol=lf` zorlandı (`5ae2304`).

### Hata avı — v1.2.1 ✅ (2026-08-15)

Kod incelemesinde çıkan ve **VM'de doğrulanan** kusurlar (Ubuntu 24.04.4 @ .151,
Rocky 9.8 @ .190):

| # | Kusur | Etkisi |
|---|---|---|
| 1 | `run_apply()` son satırı `[[ -n "$DEADMAN_MIN" ]] && arm_deadman ...` | **`--deadman` verilmeyen her başarılı `--apply` exit 1 dönüyordu.** `set -e` + `&&` listesi. v1.2.0 VM turu hep `--deadman` ile koştuğu için maskelenmişti. |
| 2 | `create_backup()` `tar` hatasını yalnız uyarıyordu | Eksik/bozuk arşiv apply'ı durdurmuyordu; `revert_hardening()` arşivde olmayan dosyaları **sildiği** için `--unapply` config öğütücüsüne dönüyordu. |
| 3 | `download_conf()` yalnız `<id>-<sürüm>.yml` deniyordu | Arch'ta `VERSION_ID` yok → `arch-rolling.yml` aranıyordu; **`profiles/arch.yml` hiç ulaşılamıyordu.** Tüm Arch yolu ölü koddu. |
| 4 | `usage()` her durumda `exit 0` | Yanlış yazılmış bayrak / mod verilmemesi CI'da **temiz koşu** gibi görünüyordu. |
| 5 | `--level` gibi değer alan bayrak satır sonunda | Döngüdeki `shift` sınırı aşıyor → `set -e` scripti **mesajsız** öldürüyordu. |
| 6 | İki mod aynı anda (`--scan --apply`) | Sessizce sonuncusu kazanıyordu — bir yazım hatası uzağı sertleştirebilirdi. |
| 7 | `run_scan_full()` katmanları doğrudan çağırıyordu | Bayat lynis raporu / erişilemez OVAL feed **tüm `--scan`'i** öldürüyor, `--min-score` barajı hiç çalışmıyordu. |
| 8 | `TMP_DIR=/tmp/linuxharden_$$`, `/tmp/ssg_$$` | Root olarak tahmin edilebilir `/tmp` yolu → symlink/TOCTOU yüzeyi. |
| 9 | `revert_hardening()` `xargs -I{} log_info` | xargs shell fonksiyonu çağıramaz → stderr'e hata. |
| 10 | `arch_basic_harden()` `limits.conf`'a her koşuda ekliyordu | Her apply'da bir çift satır daha. |
| 11 | `run_apply_arch()` `STATE_FILE` yazmıyordu | Arch'ta apply sonrası banner "Hardening applied: None" diyordu. |

**VM geçidi sonuçları (2026-08-15):**

- **Ubuntu 24.04.4 (.151):** `--install` ✓ → `--scan-compliance --level 1` **%70.1**
  (exit 0) → `--apply --level 1 --yes` **deadman'siz exit 0** ✓ (%70.1 → **%92.9**),
  yedek "archived and verified (30 paths)" → `--scan-compliance` %92.9 (exit 0) →
  `--unapply --yes` **exit 0**, `sysctl: 14 settings reloaded` ✓, paketler geri kuruldu
  (rsync/telnet/ftp/ubuntu-standard), ssh ayakta → kasten bozulmuş lynis ile
  `--scan --min-score 99`: "Lynis layer failed — continuing" → CVE katmanı yine koştu →
  **exit 2** (baraj çalıştı).
- **Rocky 9.8 (.190):** baseline `--scan-compliance --level 1` %58.5 ✓ →
  `--scan-cve` (native `dnf updateinfo`) 176 CVE / 92 advisory, exit 0 ✓ →
  argüman doğrulamaları (bilinmeyen bayrak=1, çakışan mod, eksik değer,
  yedeksiz `--unapply`=1) ✓.
- **Profil çözümleme (gerçek Linux'ta):** `arch → arch.yml` ✓,
  `ubuntu 24.04 → ubuntu-24.04.yml`, `rocky 9.8 → rocky-9.yml`,
  `opensuse-leap 15.6 → opensuse-leap-15.yml`, `debian 12 → debian-12.yml` — regresyon yok.
- **Geçitte yakalanan:** `unattended-upgrades` dpkg kilidini tutarken `--install`
  ham apt hatasıyla düşüyor → pre-flight maddesine eklendi (bölüm 2, P0).

### Konsol dostu çıktı — v1.3.0 ✅ (2026-08-15)

**Sorun:** makinenin kendi konsoluna oturan (SSH atamayan) biri için `--scan`
183 satır = 24 satırlık ekranda ~8 ekran; scrollback yok, geri bakılamıyor.

**Karar:** birleşik özet + terminal yüksekliğine göre kırpılmış detay.

- `--scan` sonunda tek **duruş kutusu**: compliance / Lynis / CVE başlık sayıları +
  en kötü kurallar + rapor yolu. Bu moddayken katmanların kendi kutuları bastırılır;
  tek katmanlı modlar (`--scan-compliance` / `--scan-lynis` / `--scan-cve`) kendi
  kutularını aynen korur.
- Listeler `TERM_ROWS`'a göre boyutlanır; ASCII banner 30 satırın altında tek satıra iner.
- **TTY değilse hiçbir şey kırpılmaz** — yönlendirme/boru/CI tam listeyi alır,
  yani log ve raporlar değişmez. `--full` terminalde de tam listeyi zorlar.
- Katmanlar subshell'de koştuğu için `POSTURE_STATS` dosyası üzerinden raporlar
  (global değişken subshell sınırını geçmez).

**Ölçüm (Ubuntu 24.04.4, gerçek 24 satırlık pty):**

| Senaryo | Önce | Sonra |
|---|---|---|
| `--scan`, 24 satırlık terminal | 183 satır (~8 ekran) | **29 satır**; kutu 19 satır, ekrana tam sığıyor |
| `--scan-compliance`, 24 satırlık terminal (Rocky) | 159 satır | **29 satır** |
| `--scan` > dosya (CI/log) | 183 satır | 154 satır, **103 kuralın tamamı** listeleniyor, kırpma yok |
| `--scan --full` terminalde | — | 142 satır (tam) |

`--min-score 99` barajı kutudan sonra hâlâ tetikleniyor (exit 2).

**Geçitte yakalanan:** ilk sürüm sessizce hiçbir şey yapmıyordu — `term_height`
`$( )` içinden çağrılıyordu, orada stdout boru olduğu için `-t 1` hep false
dönüyor. Tespit `detect_term_rows()` ile `main()`'e, substitution dışına alındı.
Bunu yalnız gerçek pty'de test etmek ortaya çıkardı; `bash -n` + shellcheck
ikisi de yeşildi.

### Tam özellik taraması — v1.3.1 ✅ (2026-08-15)

Scriptin **her modu ve bayrağı** iki VM'de koşturuldu (Ubuntu 24.04.4 @ .151,
Rocky 9.8 @ .190): 33 argüman/salt-okunur testi + 8 mutasyon testi + 5 kurulum
yaşam döngüsü testi, kutu başına. Çıkış kodlarının tamamı beklendiği gibi.

**Bulunan iki gerçek kusur:**

1. **`--unapply` 9 profilden 8'inde tam geri döndürmüyordu.** `revert_hardening()`
   yalnız `backup.config_dirs` kapsamındakini geri yükler; genişletilmiş liste
   sadece `ubuntu-24.04.yml`'ye uygulanmıştı. Rocky'de ölçüm: bir `--level 1`
   apply `/etc` altında **58 dosya** yazdı ve **hiçbiri** profilin yedek kümesinde
   değildi. scan → apply → unapply → scan döngüsü sonunda baseline'da `fail` olan
   **40 kural hâlâ `pass`** kaldı; %58.5 geri gelmedi, %73.5'te durdu.
   → `fix(profiles)`: 8 profile remediation'ın gerçekten dokunduğu yollar eklendi
   (12 → 42 yol). Rocky'de yeniden doğrulandı: **%75.0 → %98.1 → %75.0, takılı
   kural 0.** Kasten dışarıda bırakılanlar: `/etc/passwd|shadow|group|gshadow`
   (apply sonrası yapılan kullanıcı/parola değişikliklerini geri almak, bir
   maxdays ayarının kalmasından çok daha kötü), üretilen cache'ler
   (`ld.so.cache`, `hwdb.bin`) ve `config` dışındaki `/etc/selinux`.

2. **`--fix-cve` başarı diyor ama yama devrede değil.** *(reboot sonrası doğrulandı:
   kutu `687.39.1` ile açıldı, `--scan-cve` **93 → 0**; yani o 93 CVE tarayıcı
   hatası değil, gerçekten reboot bekleyen açıklardı. `reboot_pending_reason()`
   artık iki kutuda da boş dönüyor. `--fix-cve → reboot → --scan-cve = 0` döngüsü
   uçtan uca kapandı.)* Rocky'de 156 paket
   yamalandı, `dnf check-update --security` temiz döndü, ama kutu hâlâ eski
   çekirdekle çalışıyordu (`687.10.1` çalışıyor / `687.39.1` kurulu) → `--scan-cve`
   93 CVE göstermeye devam etti. Sayı doğruydu, mesaj eksikti.
   → `feat(fix-cve)`: `reboot_pending_reason()` eklendi; çekirdek boşluğu varsa
   "reboot edene kadar açıksın", yalnız kütüphaneler kullanımdaysa ayrı mesaj.
   Ubuntu'da `services`, Rocky'de `kernel` sebebi doğru tespit edildi.

**Doğrulanan davranışlar:** salt-okunur invaryantı (`--scan-compliance`,
`--dry-run`, `--scan-cve`, `--scan-lynis` `/etc` ve `/var/lib/linuxharden`'a
**0 değişiklik** yazdı) · `--level 1|2` gerçekten farklı profil kullanıyor
(Ubuntu 103/125 fail, Rocky 108/193) · `--format json` yalnız `.json`, `both`
ikisini üretiyor, JSON içi tutarlı (fail sayısı = listelenen kural sayısı) ·
CVE motoru aileye göre doğru (Ubuntu OVAL/USN, Rocky native `dnf updateinfo`) ·
dead-man kuruluyor, `--confirm` iptal ediyor, ikinci `--confirm` "iptal edilecek
bir şey yok" diyor, timer gerçekten siliniyor · EPEL'siz Rocky'de
`--install-lynis` sert hata + ipucu (exit 1), `--install` uyarıyla devam (exit 0) ·
`--uninstall` → kaldırılmışken tarama anlaşılır hatayla duruyor → `--install` →
skor aynı.

**Buradan çıkan maddeler (hepsi bitti):**

- [x] **OVAL feed cache'ini tazeleme yolu yok.** ✅ v1.4.0 `--refresh-feed`.
      Ubuntu'da doğrulandı: bayraksız cache kullanılıyor, bayrakla yeniden
      indiriliyor (feed mtime değişti). Cache mesajı da bayrağı hatırlatıyor.
- [x] **`--conf` profil/distro uyuşmazlığını uyarmıyor.** ✅ v1.4.0. `parse_conf()`
      artık `meta.distro`/`meta.version` okuyup `DISTRO_ID` ile karşılaştırıyor;
      uyuşmuyorsa uyarıp devam ediyor (`--conf` bir override, hata değil).
      İki kutuda doğrulandı: `--conf profiles/arch.yml` uyarıyor, doğru profil 0 uyarı.
- [x] **CVE modları yabancı profille sessizce yanlış sonuç veriyor.** ✅ v1.8.4.
      Rocky'de `--conf ubuntu-24.04.yml` ile `--scan-cve` Ubuntu OVAL feed'ini
      indirip "0 CVE", `--fix-cve` apt-get bulamayıp "up to date" diyordu.
      `require_native_profile()`: `--scan-cve`/`--fix-cve` `meta.distro` ≠ `DISTRO_ID`
      ise exit 1 (`--scan` içinde CVE katmanı uyarıya düşer). Diğer modlar uyarıp devam.
      Rocky 9.9 + Ubuntu 24.04'te doğrulandı: yerel profil etkilenmedi, yabancı profil exit 1.
- [x] **Yedekler birikiyor (ölçüldü).** ✅ v1.4.0 `--keep N` ile çözüldü (yukarı).

### Yardım çıktısını katmanlama — v1.4.1 ✅ (2026-08-15)

**Sorun:** v1.3.0'da `--scan`'i 183 → 29 satıra indirdik ama `--help`'e hiç
dokunmamıştık. 11 mod + 12 seçenek = **44 satır** (+banner) → 24 satırlık
konsolda iki ekran. Aynı problem, düzeltilmemiş yer. Dahası hata yolu daha
kötüydü: `--bogus` yazınca önce hata basılıyor, sonra 44 satır yardım onu
ekrandan kaydırıyordu — operatörün ihtiyacı olan tek satır kayboluyordu.

**Karar:** bayrak silme yok (hepsi kullanımda ve dokümanlı), sunumu katmanla.

- `usage()` → günlük set: 5 mod, 5 seçenek, 3 örnek. **22 satır.**
- `usage_full()` → `--help all` (veya `full`): her bayrak, gruplu (modlar ·
  seçenekler · tek katman · raporlama/CI · ince ayar · seviyeler · örnekler ·
  çıkış kodları). 51 satır, opt-in.
- `usage_error()` → hata + tek satır mod listesi + `--help` işareti. **Yardım
  basmıyor**, çünkü basarsa hatanın kendisi ekrandan kayıyor.
- `banner` artık `parse_args`'tan **sonra** çağrılıyor: yardım ve hata çıktıları
  logonun altından değil ekranın tepesinden başlıyor.

**Ölçüm (Git Bash, ANSI temizlenmiş):**

| Çıktı | Satır | En geniş satır | Çıkış kodu |
|---|---|---|---|
| `--help` | **22** | 75 sütun | 0 |
| `--help all` | 51 | 79 sütun | 0 |
| argümansız | 22 (kısa yardım) | — | 1 |
| `--bogus` | 4 | — | 1 |

**README'ler:** `## Hızlı başlangıç` bloğu en üste alındı (klonla → install →
scan → dry-run → apply → unapply); `Özellikler` bölümü `Ne yapar` başlığıyla
katman tablosuna dönüştürüldü (Parametreler ile birebir tekrar ediyordu);
`Parametreler` tablosu `--help` ile aynı şekilde ikiye bölündü — **Günlük** (10
satır) açıkta, gerisi `<details>` altında üç grup halinde. Her iki dil de aynı.

**Not:** shellcheck bu iş sırasında geliştirme makinesinde kurulu değildi;
`bash -n` + `check-docs.py` + davranış ölçümleri yeşil. shellcheck bir sonraki
VM turunda koşturulmalı.

### Motor satırı + severity dökümü — v1.4.2 ✅ (2026-08-15)

**Sorun 1:** tarama başında yalnız `[✓] oscap 1.3.9 — OK` yazıyordu. Lynis kurulu
mu değil mi belli değildi; eksikse uyarı **dakikalar sonra**, compliance bitip
audit katmanına gelindiğinde çıkıyordu. `check_dependencies()` artık motor kümesini
tek satırda söylüyor: `Engines: oscap 1.3.9 · lynis 3.0.9`, yoksa `--install-lynis`
işaret eden uyarı. Lynis opsiyonel kalmaya devam ediyor — eksikliği asla hata değil.

**Sorun 2:** `128 fail` eyleme dönüşmüyor, kırpılmış listenin altındaki
`… +118 more failing rules` ise o 118'in içinde ne olduğunu hiç söylemiyor. Kutuya
**Failing** satırı eklendi: `128  ·  4 high · 98 medium · 22 low · 4 unknown`.
Yeni veri toplamaya gerek olmadı — kutuyu çizen python zaten ARF'i parse edip
severity tutuyordu; parse yukarı alındı, liste hem sayım hem listeleme için
kullanılıyor. Kuyruk `W-23` sütuna kırpılıyor, böylece dört haneli sayılar sağ
kenarı bozamıyor. Kutu 4 sabit satıra çıktığı için liste bütçesi `h-14` → `h-15`.

**Geçitte yakalanan — invaryant #1'i kırıyordum.** İlk sürüm versiyonu
`lynis show version` çalıştırarak alıyordu. Gerçek kutuda kontrollü ölçüm:
12 saniye boşta bekleyişte sıfır oynama, ama komuttan sonra
`/var/log/lynis-report.dat` **31831 → 709 byte**. Yani `lynis show version` bir
**yazma** işlemi ve `check_dependencies()` `--scan`/`--dry-run` yolunda koşuyor —
her salt-okunur tarama Lynis raporunu siliyor olacaktı. Versiyon artık
`/usr/sbin/lynis` içindeki `PROGRAM_VERSION="3.0.9"` satırından **okunuyor**,
lynis hiç çalıştırılmıyor. `bash -n` ve shellcheck ikisi de yeşildi; bunu yalnız
gerçek kutuda kontrol grubuyla ölçmek yakaladı.

**Ölçüm (Ubuntu 24.04.4, gerçek ARF):**

| Kontrol | Sonuç |
|---|---|
| `Engines` satırı, lynis kurulu | `oscap 1.3.9 · lynis 3.0.9` |
| `Engines` satırı, lynis PATH'ten gizli | uyarı + `--install-lynis` ipucu |
| lynis dosyaları tarama öncesi/sonrası | 709 / 610286 → **709 / 610286** (değişmedi) |
| kontrol grubu (12 sn boşta) | sıfır oynama |
| kutu satır genişlikleri | hepsi **70 sütun** (4 haneli sayılarla da) |
| kutu yüksekliği, `rows=9` | 20 satır — 24 satırlık konsola sığıyor |

### SSH lockout uyarısı + terminale uyan kutu — v1.5.0 ✅ (2026-08-15)

**SSH lockout uyarısı (P0 maddesi kapandı).** `warn_ssh_lockout()`, `--apply` ve
`--dry-run` yollarında prompt'tan **önce** çalışıyor. Sadece SSH oturumundaysa
konuşuyor, kural profilde hariç tutulmuşsa susuyor, `sshd -T` ile **etkin**
`PermitRootLogin` değerini okuyup zaten `no` ise susuyor. Geri dönüş yolu
kontrolü: uid ≥ 1000, `sudo`/`wheel` üyesi **ve** dolu `authorized_keys` olan
kullanıcı arıyor; yoksa "konsol tek yol" diyor. Yeni prompt eklenmedi — mevcut
`Continue?` kapı olarak kaldı, yani `--yes` invaryantı bozulmadı.

Canlı `--apply` çıktısı (Ubuntu 24.04.4):

```
[!] This session is over SSH, and the baseline disables root SSH login.
    Rule sshd_disable_root_login sets PermitRootLogin no (currently: yes).
    This login will stop working after the apply.
[✗] No account survives this: no non-root user has both sudo and an SSH key.
    The console will be the only way back into this machine.
[✓] Dead-man switch armed for 60 min — it reverts unless --confirm arrives.
```

Admin grubunu distroya göre ayırıyor: Ubuntu'da `sudo`, Rocky'de `wheel`.

**Kutu genişliği artık terminale uyuyor.** Sabit 62 gerçek veride yetmiyordu:
Rocky 9.8 baseline'ı (193 fail, üç haneli sayılar) hem başlığı hem severity
kuyruğunu kırpıyordu (`4 unkno…`). `TERM_COLS` tespiti `detect_term_rows()`'a
eklendi (yine `main()`'den bir kez — `$( )` tuzağı). `W`: TTY yoksa 70, varsa
`min(max(cols-10, 40), 110)`.

| pty | TERM_COLS | W | kutu | sığdı mı |
|---|---|---|---|---|
| 80×24 | 80 | 70 | 78 | ✓ |
| 120×40 | 120 | 110 | 118 | ✓ (canlı `--scan` ile doğrulandı) |
| 200×50 | 200 | 110 (tavan) | 118 | ✓ |
| boru / CI | 0 | 70 | 78 | ✓ |

**Çoklu sütun — önce reddedildim, maintainer ısrar etti, yapıldı.** İtirazım
ölçüye dayanıyordu: kural adları medyan 28 / p90 41 / max 48 karakter, dar
hücrede `sshd_disable_…` beş kuralla eşleşiyor. Maintainer iki kez istedi; karar
onun, uyguladım — ama sütunlar yalnız **okunabilir kaldıkları yerde** çıkacak
şekilde:

`cell = (W - 3*(n-1)) // n`, n = mevcut severity sayısı. `cell >= 20` ise
severity başına bir sütun (`HIGH (4) │ MEDIUM (94) │ LOW (22) │ UNKNOWN (3)`),
altındaysa bugünkü düz liste. Her sütun aynı satır bütçesiyle sınırlı ve kendi
`… +N more` satırını taşıyor, böylece kutu yüksekliği baskın severity'ye
(genelde medium, fail'lerin ~%75'i) bağlı kalmıyor. Genişlik tavanı (110)
kaldırıldı — sütunların yaşaması için terminalin tamamı gerekiyor.

| Terminal | W | hücre | Yerleşim |
|---|---|---|---|
| 80 | 70 | 15 | tek sütun |
| 120 | 110 | 25 | 4 sütun |
| 160 | 150 | 35 | 4 sütun, isimlerin ~%87'si kesilmiyor |
| 200 | 190 | 45 | 4 sütun, ~%98 |
| boru / CI | 70 | 15 | tek sütun, **tüm** kurallar |

Gerçek ARF ile doğrulandı: 120→118 sütun, 160→158 sütun, 80→78 sütun/20 satır,
boru→133 satır (123 kuralın tamamı). Tüm satır genişlikleri her modda tutarlı.

**Doğrulama — Ubuntu 24.04.4, tam yaşam döngüsü 8/8 rc=0:**

| Adım | Sonuç |
|---|---|
| `--apply --level 1 --deadman 60` | rc=0, 6 dk · `PermitRootLogin` yes → **no** |
| dead-man timer | kuruldu (1) → `--confirm` sonrası **0** |
| ikinci `--confirm` | "No pending dead-man switch found" |
| apply sonrası tarama | %88.2 — 337 pass / 45 fail · Lynis 68/100 |
| `--unapply` | rc=0 · `PermitRootLogin` **yes**'e geri döndü |
| unapply sonrası tarama | %67.3 — 259 pass / 126 fail |
| `--fix-cve` | 97 güvenlik güncellemesi kuruldu, rc=0 |
| `--scan-cve` (sonra) | **0 CVE** |

`PermitRootLogin` yes → no → yes zinciri hem lockout teşhisinin hem de
`--unapply`'ın tam geri döndürdüğünün doğrudan kanıtı.

### Basılan komutların hiçbiri çalışmıyordu — v1.5.0 ✅ (2026-08-15)

Maintainer yakaladı: `Retry later with: sudo linuxharden.sh --install-lynis`.
Bu komut **hiçbir zaman çalışmıyordu** — araç `$PATH`'te değil.

Kök neden: `basename "$0"` nasıl çağırırsan çağır çıplak `linuxharden.sh`
veriyor. Ölçüldü: `bash t.sh` → `t.sh`, `./t.sh` → `t.sh`, `bash /tmp/t.sh` →
`t.sh`. Yani hiçbir çağırma biçiminde çalışan bir komut üretmiyor. **11 yerde**
kullanılıyordu; biri ([:1619]) `sudo bash` diyordu, diğer 10'u demiyordu — kendi
içinde de tutarsız.

Çözüm: `SELF_CMD="bash ${SCRIPT_DIR}/linuxharden.sh"` — mutlak yol (cwd'den
bağımsız) ve `bash` üzerinden (executable bit kaybını tolere eder; depo Windows'ta
da checkout ediliyor). Tüm çalışma-zamanı ipuçları buna geçti; `usage()`
örnekleri README'nin biçimiyle uyumlu `./linuxharden.sh` oldu.

Ubuntu'da kanıt:

```
yeni:  bash /opt/hardenix/linuxharden.sh --help   → başka dizinden ÇALIŞTI (rc=0)
eski:  linuxharden.sh --help                      → command not found
```

**Aynı sınıfta taranan ve bulunan diğer üç hata:**

1. **Sabitlenmiş `apt-get`.** "oscap eski" uyarısı dokuz distronun dördünde var
   olmayan `apt-get install --reinstall` basıyordu. Artık `$PKG_MANAGER`'a göre:
   `dnf reinstall` / `zypper install --force` / `pacman -S`.
2. **Kendi yeni eklediğim `Engines:` ipucu.** RHEL ailesinde `--install-lynis`
   öneriyordu ama EPEL olmadan o komut da başarısız — kullanıcıyı çalışmayan
   komuta yönlendiriyordum. Artık dnf/yum'da önce `epel-release` diyor.
   Üç paket yöneticisiyle de doğrulandı.
3. **`X.X.XX` yer tutucusu.** SSG manuel kurulum talimatı literal `X.X.XX`
   içeriyordu, yapıştıran 404 alırdı. Üstelik gereksizdi: `--install-openscap`
   bu indirmeyi zaten kendisi yapıyor. Mesaj artık önce onu gösteriyor,
   sürümü de `SSG_FALLBACK_VER` global'inden gerçek değerle yazıyor.

**Kural olarak yazıldı** (`docs/script-internals.md`): basılan her komut
yapıştırıldığında çalışmalı; kendine referans `$SELF_CMD`, paket yöneticisi
komutları `$PKG_MANAGER` üzerinden ya da onu test etmiş bir dalın içinden.

### CVE katmanı düzeltmeleri — v1.5.1 ✅ (2026-11-03)

- [x] Debian/SUSE `--scan-cve` özeti her zaman **0 CVE** gösteriyordu: yalnız
      `class="patch"` (Ubuntu USN) sayılıyordu; Debian/SUSE `class="vulnerability"`,
      Debian'da CVE yalnız `<reference source="CVE">` içinde. Gerçek bookworm /
      Leap 15.6 / noble feed'leri + sentetik results ile doğrulandı: Debian 0→1033,
      SUSE 0→60, Ubuntu çıktısı ve posture istatistikleri birebir aynı.
- [x] apt'de kernel güvenlik güncellemesi `--fix-cve` listesine girmiyordu
      (`apt-get -s upgrade` yeni ABI paketini "kept back" bırakır) → `dist-upgrade -s`.
- [x] zypper `102` (reboot gerekli) / `103` (zypper kendini yamaladı) "failed"
      sayılıyordu → bilgi kodu; 103'te ikinci `zypper patch`.
- [x] dnf `updateinfo` hatası boş rapor = "0 CVE" görünüyordu → hata.
- [x] OVAL feed: yalnız HTTPS (redirect dahil); yarım açılan feed 24 saat cache'te
      kalmıyor.
- [x] Ubuntu 24.04 VM'de (192.168.1.151, temiz snapshot) uçtan uca doğrulandı —
      bkz. v1.8.1 kaydı: `--fix-cve` `linux-image-6.8.0-147-generic`'i kurdu.
- ↪ Debian 12 / Leap 15.6'da gerçek `--scan-cve` → bölüm 2 P1'e taşındı.

### CVE çıktısı: advisory listesi + kapsam dışı paketler — v1.6.0 ✅ (2026-11-03)

Canlı Ubuntu 24.04 GitLab sunucusunda (192.168.1.151) `--scan-cve`: 1427 CVE / 42 USN,
**1302'si 3 kernel USN'inde**. CVE listesinin ilk 40 satırının tamamı kernel'di;
OpenSSH, sudo, curl, Bind "+1387 more" içinde kayboluyordu.

- [x] Advisory listesi CVE listesinden önce (USN/DSA başına tek satır, en kötü önce,
      terminalde en çok 10 satır). Doğrulandı: TTY'de 10 + "+32 more", pipe'ta 42 satır
      = kutudaki "Fixing advisories".
- [x] Dağıtım arşivi dışı paket uyarısı (`third_party_packages()`, apt list
      dosyalarındaki `Origin:`). Doğrulandı: 7 paket (docker-*, containerd.io,
      gitlab-ce) — `pro security-status` ile aynı sayı.
- [x] Aynı kutuda `apt-get -s` ile doğrulandı: eski `upgrade -s` kernel'i "kept
      back" bırakıyordu; `dist-upgrade -s` + `install --only-upgrade`
      `linux-image-6.8.0-147-generic`'i kuruyor (v1.5.1 düzeltmesi).
- ↪ dnf karşılığı (üçüncü parti paketler) → bölüm 2 P1'e taşındı.
- [x] `unattended-upgrades` açık (`Unattended-Upgrade "1"`) ama stamp 2026-04-18'de
      kalmış, 80 güvenlik paketi bekliyor → `report_auto_updates()` (v1.7.0).
      Sunucuda doğrulandı: "enabled … but last ran 2026-04-18 (199 days ago)".
      dnf-automatic yolu yalnız stub'la test edildi (dnf kutusu yok).

### `--fix-cve` kernel satırı + CVE satırında paket adı — v1.8.0 ✅ (2026-11-04)

- [x] `--fix-cve` onaydan önce `Running kernel : …` / `Kernel update : …` yazıyor.
      Sunucuda (çalışan 6.8.0-147, kernel güncellemesi yok) "none in this batch";
      yeni ABI / aynı-ABI rebuild (Debian) / dnf / zypper stub'la doğrulandı.
- [x] "Ubuntu'da RHEL CVE'si görünüyor" (CVE-2026-16118): yanlış alarm değil —
      Ubuntu USN-8794-1 (glib2.0, düzeltme 2.80.0-6ubuntu3.9). CVE numarası vendor'dan
      bağımsız; web araması Red Hat sayfasına düşüyor. Satıra paket adı eklendi:
      `CVE-2026-16118  USN-8794-1  glib2.0`. Kernel USN'leri → `kernel`, LSN → `livepatch`.

### `--fix-cve` `-updates`'te yenisi olan güvenlik yamalarını atlıyordu — v1.8.1 ✅ (2026-11-04)

Temiz snapshot'tan Ubuntu 24.04 VM (192.168.1.151), uçtan uca:

| Adım | Sonuç |
|------|-------|
| `--install --yes` | oscap + SSG + Lynis kuruldu |
| `--scan-cve` (kernel 6.8.0-139) | **1439 CVE / 45 advisory** (1302'si 3 kernel USN'i) |
| `--fix-cve --yes` | `Running kernel : 6.8.0-139` · `Kernel update : 6.8.0-147` · 77 upgraded + 7 new · reboot uyarısı ✓ |
| `--scan-cve` (reboot öncesi) | 1312 — kernel 1302 + **GLib 9 + SQLite 1 hâlâ açık** ✗ |
| düzeltme sonrası `--fix-cve` | 5 paket (glib ×4, libsqlite3-0) · 5 upgraded |
| `--scan-cve` (reboot öncesi) | 1302 — yalnız kernel (çalışan kernel'e bakıyor) |
| reboot → `--scan-cve` | **0 CVE / 0 advisory** · `--fix-cve`: "No pending security updates" |

- [x] Kök neden: güvenlik yaması `noble-security`'de (glib `3.9`), ama `noble-updates`'te
      daha yeni `3.10` var → aday 3.10, `Inst` satırında "security" geçmiyor → atlanıyor.
      Çözüm: `apt-get -s -t <codename>-security dist-upgrade` (aday = güvenlik sürümü);
      kurulum yine `--only-upgrade` ile en yeni sürümü (yamayı içeren) kuruyor.
- [x] `--apply` / `--unapply` smoke döngüsü aynı VM'de (v1.8.2):

      | Adım | Compliance (L2) | Lynis |
      |------|-----------------|-------|
      | baseline | 64.7 % (240/131) | 62 · 0 uyarı |
      | `--dry-run --level 1` | L1 68.2 %, 108 kural | — |
      | `--apply --level 1 --deadman 40` | L1 68.2 → **93.4 %**, hata 0, SSH ayakta | — |
      | `--confirm` | dead-man timer kalktı | — |
      | `--scan` | 88.0 % (L1 ölçümü 93.4 %) | 73 |
      | `--unapply --yes` | 7 paket geri kuruldu, servisler, sshd restart | — |
      | `--scan` | **66.5 %** (256/129) | 67 · 3 uyarı |

      3 Lynis uyarısı unapply kalıntısı değil: remediation'ın *eklediği* `aide`, `postfix`
      (aide → bsd-mailx) bilinçli olarak kalıyor (SMTP banner, AIDE DB yok) + oturumda
      yüklenen iptables modülleri (reboot'ta gider).

### `--full` / pipe CVE listesi 40 satırda kesiliyordu — v1.8.2 ✅ (2026-11-05)

- [x] `cve_list_budget()` "0 = sınırsız (pipe, --full)" diyor ama iki özet de
      `LIMIT = budget if budget else 40` kullanıyordu. Artık `len(items)`. Doğrulandı:
      bütçe 0 → 4688/4688 satır, "+more" yok; bütçe 30 → kırpılıyor.
- [x] unattended-upgrades kök nedeni (temiz snapshot, `APT::Periodic::Verbose "2"`):
      u-u **çalışıyor**; paket listeleri hiç yenilenmiyor. `apt-daily.timer`
      `RandomizedDelaySec=12h`, `FixedRandomDelay=no` → her boot'ta timesyncd'nin ilk
      senkronu (21:16:11) gecikmeyi yeniden zarlıyor (21:18 → 22:03 kaydı gözlendi);
      VM her açılışta birkaç dakika açık → `update-success-stamp` 2026-09-12'de kaldı.
      Bayat listeyle u-u "No packages found… (success)". Listeler yenilenince aynı u-u
      kernel 147 dahil her şeyi kurdu ("All upgrades installed").
      → v1.8.3: `report_auto_updates()` liste yaşını da kontrol ediyor; doğrulandı:
      "ran 2026-11-04, but the package lists were last refreshed 2026-09-12 (53 days
      ago)" → `apt-daily.service` sonrası "on … last run 2026-11-04".

### `pipefail` + `grep -q` yarışı (SC2337) — v1.11.2

`... | grep -q` eşleşmede erken çıkınca soldaki komut SIGPIPE alabiliyor ve eşleşme "yok"
sayılıyordu: admin grubu (SSH lockout uyarısı), OVAL cache tazeliği, `unattended-upgrades`
kurulu mu, `--confirm` dead-man kontrolü. Boru hattı kaldırıldı.

- [x] VM'de doğrulandı (2026-12-29, Ubuntu 24.04 + Rocky 9.9): `--confirm` dead-man'i iptal
      etti, OVAL cache ve `unattended-upgrades` tespiti doğru. Admin grubu satırı tetiklenmedi.

### Bulgular (kalıcı, davranışı etkiler)

- **Mask sırası:** boş sistemi hardenleyip **sonra** nginx/apache kurarsan servis maskeli
  gelmez — SSG yalnız apply anında var olan paketi maskeler. Golden-image akışı:
  **önce hardenle, sonra kur.**
- **Debian 12/Fedora**, SSG'de CIS yokken seçilen ANSSI BP-028 / OSPP'yi kullanıyor; orada
  `--level 2|1` = strict|light baseline, literal CIS seviyesi değil.
- **RHEL rebuild'leri** (Rocky/Alma) `--scan-cve` için OVAL kullanmıyor (over-report
  ediyor) → native `dnf updateinfo` (`scan_cve_dnf()`).
