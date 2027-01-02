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

- [x] **`protect_sudo` ve `protect_ssh_keys` ayrı yöneticileri "kurtuldu" sayabiliyordu** (v1.29.3): hesap başına tek
      ölçüt, hem girebiliyor (`can_login`) hem tam sudo'su kalıyor (`full_sudo`). SSH uyarısı da aynısını kullanıyor.
- [x] **Root'a geçiş yolu kalmayabiliyordu** (v1.29.4): `protect_su()` — root parolalıysa, giriş yapabilen hiçbir
      hesapta tam sudo ya da su grubu üyeliği kalmıyorsa su kuralı hariç.
- [x] **LDAP/SSSD yöneticileri ve farklı `AuthorizedKeysFile` korumalara görünmüyor** (v1.29.5): anahtar artık sshd'nin
      okuduğu dosyalardan (`user_keys`) aranıyor; dizin servisi, `AuthorizedKeysCommand`, `TrustedUserCAKeys` için uyarı.

### P1 — Geri alma ve dead-man

- [x] **Fix'lerden önce duran ya da yarıda ölen ilk apply, sonraki `--unapply`'a eklenen dosyaları sildiriyordu**
      (v1.29.11, Rocky 9'da silme görüldü): `incomplete` işareti artık ilk değişikliğin hemen önünde; ölen yedeğin
      dosya ve kaldırılan paket listesini biten apply yazıyor. Ölen apply ile sonraki arasında eklenen dosya yine silinir.
- [x] **Yarıda ölen ikinci apply'dan sonra `--unapply` sonradan eklenen dosyaları silebiliyordu** (v1.29.6): liste
      yerinde kalıyor, yarım çalıştırma `files_pending.txt` ile ayrılıyor.
- [x] **Dead-man script'i çalıştırıldığı yerden çağırıyordu** (v1.29.7): geri alma `/var/lib/linuxharden/deadman/`
      altındaki root'a özel script + profil kopyasından çalışıyor; checkout silinip reboot edilse de geri alıyor.
- [x] **Yarıda ölen apply'da açılan servisler açık kalıyordu** (v1.29.8): ilk değişiklikten önceki hal diske yazılıyor
      (`pending_*`); servis, kernel argümanı, fcontext kuralı ve `sugroup` kaydını `--unapply` ya da sonraki apply çıkarıyor.
- [x] **`create_backup()` eksik yedeği kabul ediyordu** (v1.29.9): `if !` içinde `set -e` kapalı; servis ya da paket
      sorgusu başarısız veya boşsa apply duruyor, `--unapply` sorgu hatasını yutmuyor.
- [x] **`if !` / `||` içinde çağrılan fonksiyonlar tarandı** (v1.29.10): `--scan`'in Lynis/CVE katmanlarında `set -e`
      kapalıydı; `grubby`, feed `mv`, eklenen paket ve `rpm -qc` sorgusu hataları yutuluyordu.
- [x] **Sistem hesaplarının kapatılan shell/parolası geri gelmiyordu** (v1.29.12): apply'ın değiştirdiği shell ve
      kilit `accounts_changed.txt`'ye yazılıyor (hash yok), `--unapply` yalnız hâlâ o halde olanı geri alıyor.
      Boş parolalı hesap bilerek kilitli kalıyor.
- [x] **Boşaltılan `sugroup` ve `shadow` üyeleri geri gelmiyordu** (v1.29.13): apply'ın çıkardığı üyeler
      `groups_removed.txt`'ye yazılıyor, `--unapply` `gpasswd -a` ile geri ekliyor. Eski yedeklerde bu liste yok.
- [x] **Geri alma hataları yutuluyordu** (v1.29.14): servis enable/disable hatası artık "Revert INCOMPLETE";
      parola süresi ve paket sorgusu hatası yakalanıyor; `--conf`'suz `--unapply` yedekteki `profile.yml`'yi okuyor;
      yarıda ölen unapply GRUB'u yeniden üretiyor; apply'ın değiştirdiği canlı `sysctl` değerleri geri yazılıyor.
- [x] **Apply'ın durdurduğu servis yeniden başlamıyordu** (v1.29.15): çalışan birimler yedeğe yazılıyor
      (`services_active.txt`); önce çalışan, enabled olan ve şimdi duran birim unapply'da başlatılıyor
      (Ubuntu 24.04 `apport`, Rocky 9 `rpcbind`).

### P2 — Dürüst rapor

- [x] **`error` ve tanınmayan sonuçlar puandan düşüyordu** (v1.29.16): artık puana karşı sayılıyor ve ham
      metniyle gösteriliyor (`arf_counts`, tek sayaç). 12 dağıtımdan yalnız Leap 16.1'de 1 `error` çıktı.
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

### İzlenen

- [ ] **Ubuntu 24.04'te bir L1 apply `exit 1` verdi** (2027-01-01, v1.29.9 testi): yedek alındıktan sonra, unapply da 1;
      log reset'le gitti, üç tekrarda çıkmadı. Tekrar ederse `/tmp` logu ve `latest/*.err` alınır.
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

- RHEL 8/9/10 denenmedi (abonelikli imaj yok, 2027-01-02); profiller Rocky ve AlmaLinux ile ortak kodu kullanıyor.
- Apply'ın kurduğu paketler kalır; bu yüzden `--unapply` sonrası puan baseline'dan yüksek çıkabilir.
- Apply'ın durdurduğu ama enabled olmayan (elle başlatılmış) servis `--unapply`'da başlatılmaz.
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
