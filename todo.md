# hardenix — TODO

Projenin tek planlama dosyası. Burada yalnız **açık işler**, kapsam kararları ve test prosedürü durur. Biten işin kaydı
git geçmişinde ve `CHANGELOG.md`'de, VM sonuçları `docs/test-results.md`'de.

## Amaç

**Bir sunucuyu erişimi kaybetmeden sıkılaştırmak, ne değiştiğini göstermek ve gerekirse hemen geri almak.**

Taramayı ve düzeltmeyi OpenSCAP + SSG yapar. hardenix'in işi onların etrafındaki güvenlik ağı: yedek, geri alma,
dead-man, kilitlenme korumaları, dağıtıma özgü kırılmaların önlenmesi ve dürüst rapor. CVE görünürlüğü ve yaması yanında gelir.

Bir iş bu cümleye hizmet etmiyorsa eklenmez. Sıra: kilitlenme → geri alma → dürüst rapor → üretim kullanımı.

## Açık işler

Kaynak: v1.28.10 incelemesi (2027-01-01). **(doğrulandı)** = VM'de ya da kodda ayrıca kontrol edildi; işaretsizler
yalnız incelemede görüldü, düzeltmeden önce yeniden üretilir. Satır numaraları yazılmadı, fonksiyon adı verildi.

### P0 — Kilitlenme

- [ ] **Parola süresi kuralları mevcut yöneticiyi anında kilitliyor** (doğrulandı). `accounts_password_set_max_life_existing`
      ve `accounts_set_post_pw_existing` CIS/STIG'de `chage` uyguluyor; parolası çok eskiyse anahtarla bile girilemiyor.
      Biter: apply öncesi süresi dolacak yönetici varsa kurallar hariç tutulur ya da açıkça sorulur; VM'de denenmiş.
- [ ] **SSH kilitlenme uyarısı `sudo` altında çalışmıyor** (doğrulandı). `sudo` `SSH_CONNECTION`'ı siliyor,
      `warn_ssh_lockout()` hemen dönüyor. Biter: `sudo bash linuxharden.sh --apply` uyarıyı basar.
- [ ] **`protect_sudo` ve `protect_ssh_keys` ayrı yöneticileri "kurtuldu" sayabiliyor:** biri sudo'yu, diğeri anahtarı
      tutar, ikisi de kullanılamaz. Biter: aynı hesap hem girebiliyor hem root olabiliyor olmalı.
- [ ] **Root'a geçiş yolu kalmayabiliyor:** `su` boş `sugroup`'a kısıtlanır, root SSH kapanır (`protect_sudo`, root
      parolalı ya da sudo'suz makine). Biter: böyle makinede kural hariç.
- [ ] **LDAP/SSSD yöneticileri ve farklı `AuthorizedKeysFile` korumalara görünmüyor.** Biter: görülemeyen durumda uyarır.

### P1 — Geri alma ve dead-man

- [ ] **Yarıda ölen ikinci apply'dan sonra `--unapply` sonradan eklenen dosyaları silebiliyor** (doğrulandı).
      `run_apply()` `files_after.prev`'i "bayat" diye siliyor. Biter: birim testi (apply, dosya ekle, ölen apply, apply, unapply).
- [ ] **Dead-man script'i çalıştırıldığı yerden çağırıyor** (doğrulandı). `/tmp` + reboot ya da taşınan dizin = geri alma yok.
      Biter: `arm_deadman()` `--schedule` gibi root'a özel kopya kullanır; reboot'lu VM testi.
- [ ] **Yarıda ölen ilk apply'da açılan servisler açık kalıyor,** geri alma "başarılı" diyor (`services_enabled_after.txt`).
- [ ] **`create_backup()` eksik yedeği kabul ediyor:** `systemctl`/paket sorgusu başarısızken "Backup complete";
      boş servis listesiyle unapply her servisi kapatabilir. Biter: sorgu başarısızsa apply durur.
- [ ] **Sistem hesaplarının kapatılan shell/parolası geri gelmiyor** (`no_shelllogin_for_systemaccounts` ve benzeri).
- [ ] **Geri alma hataları yutuluyor:** servis `enable/disable/unmask` `|| true`; yedekteki `profile.yml` okunmuyor
      (`--conf` ile apply, düz `--unapply`); yarıda kesilen unapply GRUB'u yeniden üretmiyor; yalnız hardening'in
      koyduğu `sysctl` değeri reboot'a kadar canlı kalıyor.

### P2 — Dürüst rapor

- [ ] **`error` ve tanınmayan sonuçlar puandan düşüyor** (doğrulandı): 1 pass + 50 error = %100. Biter: ayrı sayı, ham metniyle.
- [ ] **CVE taraması profilin dağıtım sürümüne bakmıyor** (doğrulandı): OS yükseltmesinden sonra zamanlı tarama eski feed'i kullanır.
- [ ] **"0 CVE" / "güncel" yanlış olabiliyor:** boş/`unknown` OVAL sonucu; `apt-mark hold` ve `exclude=` ile tutulan güncellemeler.
- [ ] **Çıkış kodları:** `--scan`'de katman hatası exit 0; `--min-score` CVE modunda sessizce yok sayılıyor;
      `--last` başarısız taramanın ARF'ini gösterebiliyor.
- [ ] **Başkasının yazabildiği `--report-dir`'e güveniliyor** (dikilmiş feed, symlink).

### P3 — Üretim kullanımı (P0–P2 bitince)

- [ ] **Sürüm etiketi** (son etiket v1.2.0).
- [ ] **JSON raporda** makine, profil, SSG sürümü, hariç tutulan kurallar.
- [ ] **Sabit SSG sürümü:** GitHub'dan indirme "latest" alıyor.
- [ ] **Siteye özel değerler** (parola süresi vb. XCCDF değerleri): tasarım ister.

### Dışarıyı bekleyen

- [ ] **SSG:** `require_singleuser_auth` [#15583](https://github.com/ComplianceAsCode/content/issues/15583),
      `ssh-keysign` [#15584](https://github.com/ComplianceAsCode/content/issues/15584), `ntpsec`
      [#15585](https://github.com/ComplianceAsCode/content/issues/15585). Leap'te `sudoers_validate_passwd` `/usr/etc/sudoers`'ı
      bilmiyor. Düzelince profillerdeki hariç tutmalar kalkar.
- [ ] **Ubuntu 26.04 profili:** SSG 0.1.83 datastream'inde profil yok.
- [ ] **RHEL 8/9/10 doğrulaması:** abonelikli imaj gerekiyor.

### İzlenen

- [ ] **Leap 16.1'de doğrulama taraması bir kez takıldı** (2027-01-01): `oscap` `futex`'te, D-Bus açık; tekrar etmedi.
      Tekrar ederse `gdb` ile yığın al.
- [ ] **RSA anahtarlı yöneticiyle FIPS yolu** Alma 9'da denendi; Rocky'de denenmedi.

### En sona

- [ ] **Zamanlı tarama bildirimi** (e-posta/webhook).

## Yapılmayacaklar

- **Yeni güvenlik modülleri:** firewall sihirbazı, fail2ban, AIDE zamanlama, mount sıkılaştırma ve benzerleri (2027-01-01).
  SSG ile çakışır, her biri ayrı geri alma borcu getirir. Bilinen bedel: sıkılaştırılan makinede firewall politikası yok.
- **Yeni dağıtım**, mevcut P0–P2 bitmeden.
- **Arch Linux** (2027-01-01): SSG içeriği yok; gerçek makinede hiç denenmeyen fallback kaldırıldı (v1.29.0).
- **Fedora ve dnf5** (2027-01-01): sunucuda az kullanılıyor (v1.29.0). RHEL 11 için dnf5 desteği git geçmişinden alınır.
- **Web UI / merkezî filo yönetimi** (2027-01-01): filo için Ansible + `--yes`, `--format json`, çıkış kodları.
- **Container/imaj taraması, SIEM, ajan mimarisi:** Trivy/Grype, Vuls/OSV, Wazuh bunu yapıyor.
- **Script'i modüllere bölmek ya da başka dile yazmak:** tek dosya dağıtım modeli korunur.
- **Debian 12'yi ANSSI'den CIS'e geçirmek:** mevcut baseline'ları bozar; Debian 13 zaten CIS. İsteyen `--conf` ile verir.
- **`--apply` + `--fix-cve` birleşimi:** geri alma sözleşmesi gereği ayrı.
- **Lynis'i vendor'lamak, `--min-index` eşiği.**

## Bilinen sınırlar

- Apply'ın kurduğu paketler kalır; bu yüzden `--unapply` sonrası puan baseline'dan yüksek çıkabilir.
- Servis kuralları yalnız apply anında kurulu paketi maskeler: **önce sıkılaştır, sonra kur.**
- Debian 12 (ANSSI) için `--level 2|1` strict/light demek, CIS seviyesi değil.
- Rocky/Alma CVE için OVAL değil `dnf updateinfo` kullanır (OVAL fazla sayıyor).
- `--only-severity high`: Rocky'de `no_empty_passwords`, `medium` authselect kuralı olmadan düzelmiyor.
- EPEL kapatılırsa ondan kalan paketler dağıtım dışı diye uyarılmaz.
- Otomatik güncelleme durumu: dnf/zypper'da elle çalışma "last run" sayılmaz; apt'ta elle çalışma sonraki günlüğe kadar
  uyarı verir; başarısız durum yeniden başlatınca silinir.

## Test prosedürü

Davranış değişikliği **snapshot'a dönülebilir VM** ister; VM listesi yerelde, `CLAUDE.md` § Test VMs.

Her commit öncesi:

```sh
bash -n linuxharden.sh
shellcheck --severity=warning linuxharden.sh scripts/*.sh
python3 scripts/check-docs.py
bash scripts/test-units.sh
```

Kurulum, tarama ya da profil değiştiyse ayrıca `bash scripts/test-containers.sh` (docker, yaklaşık 10 dk).

Smoke döngüsü:

```sh
sudo bash linuxharden.sh --scan                   # baseline
sudo bash linuxharden.sh --dry-run                # hiçbir şey yazmaz
sudo bash linuxharden.sh --apply --level 1 --yes  # yedek alır
sudo bash linuxharden.sh --scan                   # yükselmeli
sudo bash linuxharden.sh --unapply --yes
sudo bash linuxharden.sh --scan                   # baseline civarı
```

İkinci `--apply` hiçbir şeyi değiştirmemeli, ardından `--unapply` yine ilk hâle dönmeli. Uzaktan apply/unapply
`nohup` ile çalıştırılır. Test sonrası VM temiz bırakılır (`--unapply` ya da snapshot).
