<img src="logo.svg" alt="" width="140" align="right">

# openwrt-yggbox

> so weil ich mal wieder in spielelaune bin. würde gerne was neu aufsetzen. einen image generator für
> openwrt. wrt1900ac. 802.11s, yggdrasil, radvd, tor. verbindungen für clients nach außen gehen nur
> über ygg oder tor

Status 25.12.2026: Der Generator baut Images mit Mesh, Yggdrasil, Tor und eigener Namensauflösung. Netz,
Firewall, Resolver und Tor sind in virtuellen Boxen getestet, **auf echter Hardware noch nichts**. Das gilt auch
für die LuCI-Seite und für Boxen ohne Internetanschluss, die sich Tor-Zugang und Uhrzeit bei anderen Boxen holen.

## Bauen und testen

```
./build.sh                    # alle Geräte aus devices/
./build.sh glinet_gl-mt3000   # nur eines
./build.sh test-x86           # Testsystem für die folgenden Zeilen
tests/run.sh                  # Peering, Sperren, Funkausfall
tests/tor.sh                  # Resolver und Tor, braucht Internet
tests/luci.sh                 # Statusdienst und Schalter der LuCI-Seite
tests/update.sh               # Updates: Signatur, Installation, was erhalten bleibt
tests/gate.sh                 # vier Boxen: Tor und Zeit ohne Anschluss, braucht Internet
tests/gate.sh anschluss       # dasselbe, am Ende verliert eine Box ihr Internet
```

Eigene Einstellungen wie SSH-Schlüssel kommen in eine `local.toml`:
`cp local.toml.example local.toml` und anpassen.

Die Images liegen danach in `build/images/<gerät>/`. Nach dem Flashen ist die Box per Kabel unter
`http://[fd79:6762:6f78::1]/` erreichbar, das Passwort ist leer und muss als Erstes gesetzt werden. Beim Cudy
AP3000 Outdoor mit nur einem Anschluss geht es über die Adresse aus dem Heimnetz oder `192.168.74.1`.

## Ziel

So etwas wie Freifunk, aber ohne zentrale Server und Infrastruktur. Ein Befehl erzeugt ein fertiges
OpenWrt-Image für einen der [unterstützten Router](HARDWARE.md). Wer eine Box damit flasht und aufstellt, ist dabei: Boxen
finden sich per Funk-Mesh und verbinden sich über Yggdrasil.

- **Clients sind vollwertige Teilnehmer.** Sie sind im Ygg-Netz direkt erreichbar und können selbst
  Dienste anbieten.
- **Nichts Zentrales.** Keine Anmeldung, keine Adressvergabe, kein Controller, kein VPN-Server. Fällt
  das Internet aus, funktioniert das Netz lokal weiter.
- **Ins übrige Internet nur über Tor**, nie direkt. Der Anschluss des Betreibers taucht dort nicht als
  Absender auf.

## Architektur

```
Client ──WLAN/LAN──> yggbox ──┬─ 200::/7 ──────> Yggdrasil ──┬─ 802.11s ──> andere yggbox
                              │                              └─ WAN ──────> Ygg-Peers
                              ├─ übriges TCP, DNS ──> Tor ───── WAN
                              └─ alles andere ──────> reject
```

- **Mesh ist nur Transport.** Über 802.11s laufen ausschließlich Yggdrasil-Verbindungen. LAN und Mesh
  werden nicht gebrückt, jede Box hat ihr eigenes Netz. Nachbarn finden sich per Ygg-Multicast.
- **Adressen.** Jede Box leitet aus ihrem Schlüssel ein eigenes `/64` aus `300::/8` ab und verteilt es
  per Router Advertisement.
- **Kein IPv4 für Clients.** Kabel-LAN und WLAN sind reines IPv6. IPv4 gibt es nur am WAN-Port. Ziele, die nur
  IPv4 können, erreicht Tor für den Client, siehe Namensauflösung.
- **Umziehen.** Wechselt ein Client die Box, ändert sich seine Adresse. Wer eine feste will, lässt
  Yggdrasil auf dem Gerät selbst laufen und peert mit der Box. Seine `200::/8`-Adresse zieht dann mit.
- **Offenes Client-WLAN.** Kein Passwort, überall derselbe Netzname. Funkverkehr ist damit mitlesbar,
  soweit ihn die Anwendungen nicht selbst verschlüsseln.
- **Offenes Mesh.** Ein gemeinsames Mesh-Passwort passt nicht zu einem Netz, dem jeder beitreten kann.
  Yggdrasil verschlüsselt Ende zu Ende, und über das Mesh ist nur Ygg-Peering erlaubt.
- **Tor transparent.** TCP wird auf Tors `TransPort` umgeleitet, DNS auf `DNSPort`. `.onion` geht über
  `AutomapHostsOnResolve`.

- **Öffentliche Ygg-Peers.** Boxen mit WAN verbinden sich ab Werk mit einigen, abschaltbar. So finden
  entfernte Inseln zueinander.

## Funk

Jede Box spannt zwei getrennte Meshes auf, daneben auf beiden Radios das Client-WLAN. Yggdrasil peert über
beide und entscheidet selbst, welchen Weg es nimmt.

| Band | Kanal | Breite | Aufgabe |
|---|---|---|---|
| 5 GHz | 100 | 80 MHz | bevorzugter, schneller Weg |
| 2,4 GHz | 1 | 20 MHz | größere Reichweite, Ersatz bei Ausfall von 5 GHz |

- **Netzweit gleiche Kanäle**, sonst finden sich die Boxen nicht. Deshalb gelten sie auch innen.
- **Kanal 100, weil Boxen draußen stehen sollen.** 5250–5350 MHz ist in Deutschland nur innen erlaubt und
  5150–5250 MHz draußen höchstens stark eingeschränkt. 5470–5725 MHz ist auch außen erlaubt, mit
  Radarerkennung (DFS). Vor Veröffentlichung am aktuellen Text der Bundesnetzagentur prüfen.
- **Radar.** Beim Start lauscht das Radio erst 60 Sekunden. Nach einem Radartreffer ist der Kanal
  30 Minuten gesperrt. Solange trägt 2,4 GHz das Mesh. Die Box darf nicht dauerhaft auf einem anderen
  5-GHz-Kanal bleiben, sondern muss danach auf 100 zurückkehren.
- **2,4 GHz mit Kanal 1 und 20 MHz**, weil OpenWrt 25.12 auf oberen Kanälen Mesh-Fehler hat.
- **Ländercode** ist Pflicht, sonst stimmen Kanäle, Leistung und Radarerkennung nicht. Standard: `DE`.
- **Priorität.** Zwischen zwei Links zum selben Nachbarn wählt Yggdrasil den mit der kleineren `Priority`: 5 GHz
  bekommt 0, 2,4 GHz bekommt 1. Fällt 5 GHz aus, dauerte der Wechsel im virtuellen Test rund 6 Sekunden. OpenWrts
  Yggdrasil-Skript reicht `Priority` für Multicast nicht durch, das Image bringt deshalb eine ergänzte Kopie mit.
- **Preis:** Mesh und Clients teilen sich auf beiden Bändern die Sendezeit. Mit jedem Hop auf demselben Kanal
  sinkt der Durchsatz.

## Firewall-Regeln

Grundsatz: Fällt Tor oder Yggdrasil aus, gibt es keine Verbindung statt einer direkten.

| Von | Nach | Regel |
|---|---|---|
| LAN | WAN | keine Weiterleitung, für IPv4 und IPv6 |
| LAN | `200::/7` | direkt über Yggdrasil, nie über Tor; gilt auch für Ygg-Adressen aus öffentlichem DNS |
| LAN, TCP | sonstige Ziele | Umleitung auf Tor |
| LAN, DNS (Port 53) | beliebig | Umleitung auf den Resolver der Box |
| LAN, NTP (Port 123) | außer `200::/7` | Umleitung auf den Zeitserver der Box |
| LAN, DNS über TLS (Port 853) | beliebig | reject |
| LAN, sonstiges UDP/ICMP | außerhalb | reject, damit Clients schnell auf TCP zurückfallen |
| Yggdrasil | LAN | offen, Clients sind erreichbar |
| Yggdrasil | Box | gesperrt außer ICMPv6, DNS für die eigenen Namen, NTP und dem [Tor-Zugang](#tor-und-uhrzeit-ohne-internetanschluss) (UDP 9054, TCP 9055); keine Verwaltung |
| Yggdrasil, LAN | über die Box ins WAN | gesperrt |
| Mesh | Box | nur, was Yggdrasil zum Peering braucht |
| LAN | Box | nur IPv6: DNS, NTP, DHCPv6 (nur Auskunft, keine Adressen), ICMPv6; Verwaltung nur per Kabel |
| Box selbst | WAN | braucht DHCP, NTP, Tor (auch für Updates), Ygg-Peers und DNS zu deren Auflösung; wird nicht eigens beschränkt |

Erreichbar heißt: weltweit und ohne schützendes NAT, siehe [Vertrauensmodell](#vertrauensmodell).

## Namensauflösung

Clients bekommen die Box als DNS-Server. Den Weg der Verbindung bestimmt danach allein die Zieladresse.

| Name | Wer löst auf | Antwort | Weg |
|---|---|---|---|
| `drucker.local` | Client selbst per mDNS | Adresse im LAN | LAN |
| `laptop.<box>.meshname` | DNS der Zielbox, über Yggdrasil | `300::/8` | Yggdrasil |
| öffentlicher Name mit Ygg-Adresse | Tor `DNSPort` | `200::/7` | Yggdrasil |
| `example.org`, `github.com` | Tor | virtuelle IPv6-Adresse | `TransPort`, Tor |
| `xyz.onion` | Tor | virtuelle IPv6-Adresse | `TransPort`, Tor |

**Tor übersetzt zwischen IPv6 und IPv4.** Der Client bekommt für jeden normalen Namen eine virtuelle
IPv6-Adresse. Tor merkt sich den Namen dazu und übergibt ihn beim Verbinden dem Exit, der per IPv4 oder IPv6
weitergeht. NAT64 und DNS64 sind nicht nötig.

Ein kleiner eigener Resolver ([yggbox-dns](files/usr/sbin/yggbox-dns), in `ucode`) entscheidet je Anfrage:

1. `.meshname`: die zuständige Box fragen.
2. `.onion`: an Tors `DNSPort`, der selbst eine virtuelle Adresse vergibt (`AutomapHostsOnResolve`).
3. Alles andere: AAAA über Tors `DNSPort` abfragen. Liegt die Antwort in `200::/7`, geht sie unverändert an den
   Client. Sonst holt der Resolver über Tors Kontrollverbindung mit `MAPADDRESS ::=name` eine virtuelle Adresse.
4. Anfragen nach A bekommen eine leere Antwort, lokale Endungen wie `.lan` verlassen die Box nicht.

Tors eigenes Automapping für alle Namen reicht nicht, weil es Ygg-Adressen verdecken würde. Die Einstellungen
stehen in [torrc](files/etc/yggbox/torrc), die Umleitung in [tor.nft](files/etc/yggbox/tor.nft.in).

Der Resolver hält höchstens 4096 Zuordnungen und verdrängt die am längsten unbenutzten. Nach einem Tor-Neustart
sind alle weg, Antworten gelten deshalb nur 60 Sekunden. Tor arbeitet im RAM. Seine Einstiegsknoten werden
höchstens einmal am Tag im Flash gesichert, damit sie Neustarts überstehen.

**Namen zwischen Boxen:** Das [Meshname-Protokoll](https://github.com/zhoreeq/meshname/blob/master/protocol.md)
kommt ohne Zentrale aus. `<box>` ist die Ygg-Adresse der Box in Base32, der Resolver rechnet daraus zurück,
welche Box er fragen muss. Die Namen sind hässlich, funktionieren aber auch in abgetrennten Inseln und lassen
sich nicht fälschen, ohne die Ygg-Adresse zu übernehmen. Lesbare Namen wie `.ygg` bietet
[ALFIS](https://github.com/Revertron/Alfis) über eine Blockchain, später als Option. Beides gibt es nicht als
OpenWrt-Paket, Meshname übernimmt der eigene Resolver mit.

Für `laptop.<box>.meshname` fragt die Zielbox per mDNS in ihrem LAN nach `laptop.local`. Geräte müssen sich also
nirgends anmelden, aber mDNS (Avahi, Bonjour) sprechen. Weitergegeben werden nur Adressen aus dem Netz der Box.

**Stolpersteine:**

- Zeigt ein öffentlicher Name auf eine Ygg-Adresse, sieht das Ziel die Ygg-Adresse des Clients. Eine Webseite
  kann so einen Besuch über Tor mit dieser Adresse verknüpfen.
- Firefox blockiert `.onion` selbst, bis `network.dns.blockDotOnion` auf `false` steht. Auch andere
  Programme tun das (RFC 7686). Zuverlässig ist Tor Browser.
- Benutzt ein Browser eigenes DNS über HTTPS, läuft das zwar durch Tor, kennt aber weder `.onion` noch
  `.meshname`. DNS über TLS (Port 853) weist die Box ab.
- Tor löst nur A, AAAA und PTR auf, also keine MX-, TXT- oder SRV-Einträge.
- mDNS bleibt im eigenen LAN und wird nicht ins Mesh weitergeleitet.

## Tor und Uhrzeit ohne Internetanschluss

Bei einem Freifunk-artigen Netz haben viele Boxen keinen eigenen Anschluss. Jede Box hat trotzdem ihren eigenen
Tor-Client. Der Dienst [yggbox-gate](files/usr/sbin/yggbox-gate) sucht ihm einen Weg nach draußen:

- **Zugang** ist eine Box, deren Tor über den eigenen Anschluss läuft. Sie bietet auf ihrer Ygg-Adresse einen Proxy
  an, der nur zu Tor-Relays aus dem aktuellen Verzeichnis verbindet. Ein allgemeiner Internetzugang ist das nicht.
- **Finden.** Jede Box fragt alle 30 Sekunden ihre direkten Mesh-Nachbarn (UDP 9054). Die nennen die Zugänge, die
  sie kennen, mit Entfernung und Alter. So spricht sich ein Zugang bis zu 8 Boxen weit herum. Nach 3 Minuten ohne
  Lebenszeichen wird er vergessen.
- **Auswählen.** Der eigene Anschluss geht vor, sonst der nächste bekannte Zugang. Die Box bleibt dabei, bis er
  ausfällt, weil jeder Wechsel laufende Verbindungen trennt.
- **Wechseln.** Es zählt, ob Tor wirklich Antworten bekommt. Bleiben sie 90 Sekunden aus oder antwortet der Zugang
  30 Sekunden nicht, ist der nächste dran, und der alte bleibt 10 Minuten gesperrt. Hört ein Weg stumm auf zu
  funktionieren, fällt das erst auf, wenn Tor etwas sendet, und dauert dann etwas länger. Auch eine Box, deren
  Internetanschluss ausfällt, weicht so auf andere aus.
- **Begrenzung.** Höchstens 100 Verbindungen je Zugang, 12 je Box. Wer seinen Anschluss nicht teilen will, setzt
  `share = false` unter `[tor]` oder schaltet es in LuCI ab.

**Uhrzeit.** Router haben meist keine Uhr mit Batterie, und Tor braucht eine richtige Zeit. Boxen mit Internet
nehmen die üblichen NTP-Server, die anderen fragen bis zu drei bekannte Zugänge. Yggdrasil selbst braucht keine
richtige Uhr, das Finden klappt also auch vorher. Clients bekommen die Zeit immer von ihrer Box: Sie kündigt sich
per DHCPv6 an, und Anfragen an fremde Zeitserver landen ebenfalls bei ihr.

Den aktuellen Stand zeigt die [LuCI-Seite](#verwaltung) oder `cat /tmp/yggbox/status` auf der Box.

## Vertrauensmodell

Jeder darf mitmachen, also auch jemand mit bösen Absichten. Das Netz prüft und sperrt niemanden. Boxen und
Clients müssen sich selbst schützen.

| Wem man begegnet | Was er kann | Was davor schützt |
|---|---|---|
| Teilnehmer im Ygg-Netz | Clients direkt ansprechen, bei öffentlichen Peers weltweit | nur die Firewall des Geräts. NAS, Drucker und Ähnliches gehören nicht in dieses Netz |
| Nachbarbox im Mesh | Verkehr verwerfen, bremsen, Umfang und Zeitpunkte beobachten | Inhalte zwischen Boxen verschlüsselt Yggdrasil. Gegen Störung hilft nur ein anderer Weg |
| Box, die einen Tor-Zugang anbietet | sehen, welche Box wann wie viel Tor-Verkehr hat; falsche Zugänge oder Entfernungen melden, um Verkehr anzuziehen oder ins Leere zu leiten | Tor prüft seine Gegenstellen selbst, mitlesen kann sie nicht. Bei Ausfall wechselt die Box. Wer viele falsche Zugänge meldet, kann die Suche trotzdem aufhalten |
| Box, die die Uhrzeit liefert | Boxen ohne Anschluss eine falsche Zeit geben. Tor verbindet sich dann nicht, und die Prüfung von Zertifikaten wird unzuverlässig | bis zu drei Quellen, aber kein echter Schutz: Lügen alle oder gibt es nur eine, gilt deren Zeit |
| Gast, der den Tor-Zugang benutzt | über den Anschluss des Betreibers Tor-Relays erreichen | nur Relays, begrenzte Verbindungen, abschaltbar. Im Internet erscheint die Adresse eines Tor-Exits |
| Wer das Image gebaut oder veröffentlicht hat | alles, was der Betreiber kann, auf jeder Box mit diesem Image, und bei jedem Update erneut | das Image [selbst bauen](#bauen-und-testen), mit eigenem Schlüssel und eigener Update-Quelle |
| Betreiber der eigenen Box | alles sehen, was nicht selbst verschlüsselt ist, und die Software ändern | HTTPS, Tor Browser, Yggdrasil auf dem eigenen Gerät |
| Jemand in Funkreichweite | offenes WLAN mitlesen oder ein gleichnamiges WLAN ohne Tor aufspannen | dasselbe. Der Name „yggbox“ beweist nichts |

Für den Betreiber: Gäste kommen nie mit der IP-Adresse seines Anschlusses ins Internet. LAN und WLAN werden nicht
ins WAN weitergeleitet, unabhängig davon, ob der Funk verschlüsselt ist.

**Updates.** Eine Box installiert nur Images, die mit einem der Schlüssel aus ihrem jetzigen Image signiert sind.
Wer den privaten Schlüssel hat, kann also jede dieser Boxen übernehmen. Der Server, meist GitHub, muss nicht
vertrauenswürdig sein: Er kann nichts unterschieben und keine alte Version zurückspielen, aber neue Versionen
verschweigen. Weil die Box über Tor lädt, erfährt er ihre IP-Adresse nicht. Ab Werk installiert die Box nichts von
selbst. Wer nie aktualisiert, betreibt eine offen erreichbare Box mit bekannten Lücken weiter.

**Protokolle.** yggbox zeichnet nicht auf, welche Namen Clients abfragen oder wohin sie sich verbinden. Das
Systemprotokoll liegt nur im RAM, wird nicht verschickt und ist nach einem Neustart weg. Ganz leer ist es aber
nicht: Der WLAN-Dienst vermerkt dort die MAC-Adressen von Geräten, die sich an- und abmelden. Außerdem kann ein
Betreiber jederzeit mehr aufzeichnen.

## Grenzen

- Transparentes Tor verbirgt die IP, macht aber nicht anonym: Browser-Fingerprints, Logins und
  App-Kennungen bleiben. Für Anonymität weiterhin Tor Browser benutzen.
- Geräte ohne IPv6 funktionieren nicht. Programme mit fest eingetragenen IPv4-Adressen auch nicht, weil Tor nur
  Namen übersetzt.
- UDP geht nicht durch Tor: QUIC, VoIP, viele Spiele und VPNs funktionieren nicht. NTP für Clients
  bietet die Box selbst an.
- Der Provider einer Box mit WAN sieht, dass Tor und Yggdrasil benutzt werden.
- Ganz ohne fremde Infrastruktur geht es nur lokal: Tor braucht seine Verzeichnisserver, und entfernte
  Mesh-Inseln brauchen Ygg-Peers im Internet.

## Bausteine

Basis: OpenWrt 25.12.7 mit offiziellem ImageBuilder. Referenzgeräte sind GL.iNet GL-MT3000 und GL-MT6000
(Target `mediatek/filogic`).

| Aufgabe | Paket | Bemerkung |
|---|---|---|
| Yggdrasil | `yggdrasil`, `luci-proto-yggdrasil` | 0.5.12, als netifd-Protokoll |
| Tor | `tor` | 0.4.9.18 |
| Router Advertisements | `odhcpd-ipv6only` | schon im Standard-Image; `radvd` gibt es im Feed nicht mehr, Alternative wäre `uradvd` |
| WLAN-Pakete von der Verwaltung trennen | `kmod-nft-bridge` | markiert sie in der Bridge |
| Verwaltung | `luci` | im ImageBuilder nicht automatisch dabei |
| 802.11s | `wpad-mesh-mbedtls` | ersetzt `wpad-basic-mbedtls`, das gar kein Mesh kann |

## Hauptrisiko: 802.11s

Die Referenzgeräte können Mesh und Access Point laut Treiber gleichzeitig. Ob das im Dauerbetrieb stabil
läuft, zeigt erst der Mesh-Test, deshalb kommt er zuerst. Das Mesh bleibt abschaltbar: Ohne es verbinden
sich die Boxen über Kabel oder WAN.

Der WRT1900AC, mit dem die Idee anfing, braucht für Mesh eine freie Firmware im Entwurfsstadium und ist
deshalb nur experimentell dabei. Details in [HARDWARE.md](HARDWARE.md).

## Image-Generator

```
yggbox.toml          Einstellungen: Namen, Kanäle, Peers; eingecheckt
local.toml           eigene Abweichungen, Vorlage: local.toml.example; in .gitignore
devices/             ein Profil je Gerät: Target, Profilname, Radios, Zusatzpakete
files/               Dateien fürs Image: Firewall, Ersteinrichtung
render.py            prüft die Einstellungen und füllt files/
release.py           Images für eine Veröffentlichung bauen und signieren
build.sh             ImageBuilder laden, prüfen, Templates füllen, bauen
tests/               virtuelle Boxen: run.sh fürs Netz, tor.sh für Resolver und Tor, gate.sh für Boxen ohne
                     Anschluss, luci.sh für die Verwaltungsseite, update.sh für Updates
```

- Ein Image je Gerätetyp, gleich für alle Betreiber. Der Ygg-Schlüssel entsteht beim ersten Start, liegt also nie im Image.
- Das Standard-Image enthält keine Geheimnisse und kann veröffentlicht werden. Nur so kann jeder
  mitmachen. Das Verwaltungspasswort setzt der Betreiber beim ersten Start per Kabel.
- `build.sh glinet_gl-mt3000` baut ein Gerät. Geräteabhängiges steht nur in `devices/`.

## Verwaltung

Per LuCI und SSH, nur über Kabel. Nach der Anmeldung öffnet sich die Seite „yggbox“, die im Normalfall reicht:

| Status | Einstellungen |
|---|---|
| Nachbarn je Band mit Signal und aktivem Weg | Name der Box |
| eigene Ygg-Adresse, Netz und Meshname | Internetanschluss: DHCP, PPPoE, statisch oder keiner |
| Tor bereit oder nicht, über welchen Zugang, bekannte Zugänge | öffentliche Ygg-Peers an/aus |
| Funk: Kanal, Radarsperre, falscher Kanal | Tor-Zugang teilen an/aus |
| Version, Updates suchen und installieren | Updates automatisch an/aus |
| RAM, Laufzeit | Sendeleistung |
| | Links zu Passwort, SSH-Schlüssel, Update, Neustart |

SSID, Mesh-ID und Kanäle zeigt die Seite nur an: Wer Mesh-ID oder Kanäle ändert, trennt die Box vom Netz.
Tor-Zwang und Firewall lassen sich dort nicht abschalten. Was hier eingestellt wird, überschreibt die
Ersteinrichtung bei einem Update nicht.

Die normale LuCI-Oberfläche bleibt für Fortgeschrittene erreichbar. Sie kann alles ändern, auch die Sperren.

Dateien: [Statusdienst](files/usr/share/rpcd/ucode/yggbox) und
[Seiten](files/www/luci-static/resources/view/yggbox/). Texte gibt es bisher nur auf Deutsch.

## Updates

Jede Box sucht einmal in der Nacht über Tor nach neuen Images, auch ohne eigenen Internetanschluss. Installiert wird
auf der Seite „yggbox“ per Klick, oder von selbst, wenn „Updates automatisch“ eingeschaltet ist. Automatische
Updates verteilen sich über vier Tage, damit ein fehlerhaftes Image nicht alle Boxen am selben Tag trifft. Eine
Rückkehr zur alten Version gibt es nicht: Startet eine Box danach nicht mehr, muss jemand hin.

Quelle und Schlüssel stehen in `yggbox.toml` unter `[update]`, eigene in `local.toml`. Ohne Schlüssel sucht die Box
nicht. Als Quelle geht jeder Webserver mit HTTPS und auch einer im Ygg-Netz (`http://[201:...]/`), den die Box dann
direkt fragt. Technik: [yggbox-update](files/usr/sbin/yggbox-update).

**Veröffentlichen:**

```
./release.py key      # einmalig: Schlüsselpaar in ~/.config/yggbox/, den öffentlichen Teil eintragen
./release.py build    # baut alle Geräte aus dem eingecheckten Stand und signiert sie
```

Danach zeigt das Skript die Befehle für ein GitHub-Release. Vorabversionen (`--prerelease`) bekommen die Boxen
nicht. Aus der `local.toml` übernimmt der Bau nur `[update]`, SSH-Schlüssel kommen also nicht ins Image. Schlüssel
wechseln: erst eine Version mit altem und neuem Schlüssel in `keys` veröffentlichen, später den alten entfernen.
Geht der einzige Schlüssel verloren, muss jede Box von Hand aktualisiert werden.

**Mit übernommenen Einstellungen** (Voreinstellung) bleiben erhalten:

- Ygg-Schlüssel und damit die Adresse der Box, das Netz ihrer Clients und ihr Meshname
- Einstellungen der Seite „yggbox“, Passwort, SSH-Schlüssel und Tors Einstiegsknoten
- Werte aus der `local.toml`, mit der die Box gebaut wurde, zum Beispiel eine eigene Mesh-ID
- eigene Firewall-Regeln und Tor-Einstellungen in `/etc/tor/torrc.d/`

Aus dem neuen Image kommen immer die Regeln von yggbox (Namen mit `ygb_`) und die [torrc](files/etc/yggbox/torrc).
Änderungen daran gehen verloren. `tests/update.sh` prüft das mit der echten Sicherung von `sysupgrade` in einer
virtuellen Box, nicht das Flashen.

**Der Ygg-Schlüssel geht verloren** bei `sysupgrade -n`, abgewähltem „Einstellungen behalten“, Zurücksetzen auf
Werkszustand und Wiederherstellung über den Bootloader. Die Box bekommt dann eine neue Adresse, und alle, die die
alte benutzen, erreichen sie nicht mehr. Wer auf die Adresse angewiesen ist, legt in LuCI eine Sicherung an. Sie
enthält den privaten Schlüssel: geheim halten und nie auf zwei Boxen gleichzeitig einspielen.

## Meilensteine

1. **Mesh-Test:** zwei Boxen, offenes Mesh auf beiden Bändern neben je einem Access Point, Kaltstart, 24 Stunden
   Dauerlauf. Dazu Ausfall von 5 GHz und simulierter Radartreffer: Verbindung läuft über 2,4 GHz weiter
   und kehrt danach auf 5 GHz zurück.
2. **Grundimage:** `build.sh` baut reproduzierbar, die Box bootet, LAN und WLAN laufen.
3. **Yggdrasil:** Clients an zwei Boxen erreichen sich gegenseitig direkt, die Verwaltung der
   Boxen ist von dort gesperrt.
4. **Tor und Sperre:** TCP, DNS und `.onion` laufen über Tor. Ein Mitschnitt am WAN zeigt keinen direkten
   Client-Verkehr, auch beim Booten und bei gestopptem Tor.
5. **Mesh einbinden:** Boxen peeren per Funk, auch über mehrere Hops und ohne WAN. Clients finden sich
   per `.meshname`.
6. **Tor ohne WAN:** Eine Box ohne Anschluss findet selbst einen Zugang und wechselt bei dessen Ausfall.
7. **Eigene LuCI-Seite** mit Status und den wenigen nötigen Einstellungen.

## Offene Fragen

- Lesbare Namen über ALFIS von Anfang an oder später? Vorschlag: später, erst RAM-Bedarf messen.
- Falsche Uhrzeit von böswilligen Boxen erkennen, etwa durch Vergleich mit dem Tor-Verzeichnis?

## Lizenz

GPL-2.0-or-later, siehe [LICENSE](LICENSE). Ausnahme: `files/lib/netifd/proto/yggdrasil.sh` ist eine geänderte
Kopie aus [openwrt/packages](https://github.com/openwrt/packages) und steht unter GPL-2.0-only.

Fertige Images enthalten viele weitere Pakete mit eigenen Lizenzen. Wer Images weitergibt, muss auch deren
Bedingungen erfüllen, bei GPL-Paketen also den passenden Quellcode zugänglich machen.
