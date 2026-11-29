# Shion

Shion, ekranının kenarında duran piksel art bir masaüstü maskotu. Claude oturumlarını takip eder. Bir iş bitince dışarı çıkıp el sallar, senden bir şey beklediğinde el kaldırır, bir şeyler ters gidince üzülür. Claude'u kullanmadığın zamanlarda kenara saklanır ve neredeyse hiç yer kaplamaz.

Takip ettiği oturumlar:

- **Claude Code**: terminalde ya da Claude masaüstü uygulamasının Code sekmesinde çalışan oturumlar
- **Claude masaüstü uygulaması**: sohbetler, Cowork ve Design oturumları

## Özellikler

- **Bitti balonu:** Bir oturum bitince Shion el sallar ve yanında "Bitti!" balonunda hangi oturumun bittiğini söyler.
- **Girdi kartı:** Claude senden bir şey sorduğunda ya da izin istediğinde (ör. `Bash: npm run build`) kart açılır. Kart, sen kapatana ya da cevap verene kadar ekranda kalır. "Oturuma git" butonu ilgili terminale ya da sohbete götürür.
- **Düşünce balonu:** Fareyle Shion'un üstüne gelince hangi oturumların çalıştığını gösterir.
- **Oturum listesi:** Shion'a tıklayınca oturumlar "Senden bekliyor / Çalışıyor / Bitti / Boşta" başlıklarıyla gruplu listelenir.
- **Konum:** Sürükleyip sol ya da sağ kenara bırakırsan oraya yapışır ve saklanır. Ekranın herhangi bir yerine bırakırsan orada durur. Birden fazla monitör desteklenir.
- **Gizleme:** Üstüne gelince çıkan ✕ ile Shion'u gizleyebilirsin. Claude'da yeni bir iş başladığında ya da bir şey bittiğinde kendiliğinden geri gelir.
- **Ayarlar:** Menü çubuğundaki ✦ ikonundan ses efektleri, boyut (80 / 120 / 160 px), konumu sıfırlama ve girişte başlatma ayarlarına ulaşabilirsin.

## Gereksinimler

- macOS 14 (Sonoma) veya üstü
- Xcode Command Line Tools: `xcode-select --install`. Xcode'un kendisi gerekmez.
- Claude Code ve/veya Claude masaüstü uygulaması

## Kurulum

```bash
git clone https://github.com/<kullanıcı-adı>/shion-session-tracker.git
cd shion-session-tracker
./install.sh
```

`install.sh` şunları yapar:

1. Uygulamayı derler ve `~/Applications/Shion.app` konumuna kurar.
2. Claude Code hook'unu `~/.shion/shion-hook.sh` konumuna kopyalar ve `~/.claude/settings.json` dosyasına ekler. Dosyayı değiştirmeden önce `settings.json.shion-backup-<tarih>` adıyla yedek alır. Senin mevcut hook'larına dokunmaz.
3. Shion'u başlatır.

### Erişilebilirlik izni

Claude masaüstü uygulamasını takip etmek için Shion'un Erişilebilirlik iznine ihtiyacı var:
**Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik → Shion'u aç**.
Terminaldeki Claude Code oturumları bu izin olmadan da çalışır.

### (İsteğe bağlı) Güncellemelerde iznin korunması

Varsayılan olarak uygulama ad-hoc imzalanır. Bu durumda macOS her yeni derlemeyi farklı bir uygulama sanar ve Erişilebilirlik iznini yeniden ister. Bunu önlemek için bir kerelik şu komutu çalıştır:

```bash
./scripts/setup-signing.sh
./install.sh
```

Bu komut, anahtar zincirinde sadece bu Mac'te geçerli olan yerel bir imza sertifikası oluşturur. İlk derlemede macOS, codesign'ın bu anahtarı kullanıp kullanamayacağını sorar. Giriş parolanı yazıp **Her Zaman İzin Ver**'e bas.

## Güncelleme

```bash
git pull
./install.sh
```

## En iyi sonuç için

- **Claude'da kenar çubuğunu açık tut.** Shion tüm sohbetleri ve Cowork oturumlarını, "girdi bekliyor" durumu dahil, kenar çubuğundaki etiketlerden okur. Kenar çubuğu kapalıyken sadece o an açık olan sohbeti görebilir.
- **Claude'un bildirimlerini aç** (Sistem Ayarları → Bildirimler → Claude, stil "Afiş" ya da "Uyarılar"). Claude penceresi arka plandayken arayüzü geç güncellenir, ama bildirimleri zamanında gelir ve Shion onları da okur.

## Nasıl çalışır, ne okur?

Her şey bilgisayarında, yerel olarak çalışır. Shion hiçbir yere veri göndermez.

| Kaynak | Yöntem | Ne okunur |
|---|---|---|
| Claude Code | Resmi [hook'lar](https://docs.claude.com/en/docs/claude-code/hooks), yerel bir Unix soketi üzerinden (`~/.shion/shion.sock`) | Olay türü, oturum kimliği, proje klasörü. İzin isteklerinde komut, sorularda soru metni |
| Claude masaüstü | macOS Erişilebilirlik API'si | Sadece buton etiketleri: kenar çubuğundaki oturum adları ve durumları (`Running`, `Awaiting input`…), `Stop response` butonu. Mesaj içerikleri okunmaz |
| Claude bildirimleri | macOS Erişilebilirlik API'si ile bildirim balonları | Sadece Claude uygulamasının gönderdiği bildirimler |

## Bilinen sınırlar

- Masaüstü uygulaması takibi, Claude arayüzündeki **İngilizce** etiketlere dayanır. Claude bu etiketleri bir güncellemede değiştirirse ya da arayüz başka bir dilde kullanılıyorsa bu kısım çalışmayabilir. Claude Code takibi resmi hook'larla yapıldığı için bu durumdan etkilenmez.
- Claude penceresi tamamen kapalıysa masaüstü oturumları takip edilemez.
- Kenar çubuğunda görünmeyen (kaydırılmış ya da kapalı bir proje grubundaki) bir oturum 15 saniye sonra "boşta" sayılır.
- Sadece sol ve sağ kenara yapışma desteklenir. Karakter yandan çıkacak şekilde çizildi.

## Kaldırma

```bash
./install.sh --uninstall       # uygulama, hook'lar ve ~/.shion silinir
./install.sh --remove-hooks    # sadece Claude Code hook'ları kaldırılır
```

Sonra istersen Shion'u Erişilebilirlik listesinden de kaldırabilirsin.

## Sorun giderme

Teşhis kaydı varsayılan olarak kapalıdır. Açmak için:

```bash
defaults write com.shion.mascot debugLog -bool true
```

Shion'u yeniden başlattıktan sonra kayıtlar `~/.shion/debug.log` dosyasına yazılır. Bu kayıtlar oturum adlarını içerir, paylaşmadan önce göz at. Kapatmak için:

```bash
defaults delete com.shion.mascot debugLog
```

## Proje yapısı

```
Sources/Shion/       Swift kaynak kodu (AppKit + WebKit)
Resources/           Info.plist, karakter oynatıcısı (index.html), arayüz (ui/ui.html), hook script'i
design/              Shion'un durum animasyonları (SVG)
ui-design/shion-ui/  Balon, kart ve liste tasarımları (HTML/CSS) ve font
build.sh             Derleme
install.sh           Kurulum, güncelleme, kaldırma
scripts/             İsteğe bağlı yardımcı script'ler
```

## Lisans

Kod [MIT lisansı](LICENSE) ile dağıtılır. Shion karakteri ve çizimleri (`design/`, `ui-design/shion-ui/shion/`) MIT lisansına dahil değildir. Tüm hakları sahibine aittir.

Arayüzde kullanılan [GNU Unifont](https://unifoundry.com/unifont/) fontu SIL Open Font License ile dağıtılır (`ui-design/shion-ui/fonts/OFL.txt`).

Shion bağımsız bir projedir. Anthropic ile bir bağlantısı yoktur ve Anthropic tarafından desteklenmemektedir.
