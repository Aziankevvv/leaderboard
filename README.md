# Casino Leaderboard für CC: Tweaked

Die Rangliste läuft auf einem eigenen Computer mit einem **Advanced Monitor, 5 Blöcke breit und 3 Blöcke hoch**, und einem Modem. Sie zeigt die Disketten-ID und den Namen der Floppy, den Nettogewinn, Siege, Niederlagen, Gewinnrate und das zuletzt bekannte Bankguthaben. Die Bank-ID ist auf **6829** eingestellt. Das Display skaliert auf `0.5`; die tatsächliche Mindestgröße beträgt 32 × 16 Zeichen.

Ein Tipp auf einen Spieler öffnet dessen Details für Texas Poker, Roulette, Blackjack MP, Blackjack Solo und Slot Machine. Dort stehen Spielanzahl, Gewinnrate und Nettogewinn pro Spiel sowie der Gesamtgewinn. Mit **BACK** geht es zurück, mit **PREV/NEXT** durch die Spielerseiten. Die Rangliste sortiert nach Gesamtgewinn.

## Installation

1. Einen Advanced Computer mit dem verbundenen 5×3 Advanced Monitor und einem Modem an dasselbe Rednet-Netz wie die Spielcomputer anschließen. Bei Wireless-Modems auf Reichweite achten; bei Wired-Modems die Kabel und Netzwerkmodems aktivieren. Wenn mehrere Monitore verbunden sind, in `leaderboard.lua` bei `monitor` den Namen eintragen.
2. `leaderboard.lua` auf diesen Computer kopieren und `leaderboard` starten. Optional für Autostart als `/startup.lua` speichern. Die Daten bleiben in `/leaderboard_data` und `/leaderboard_data.bak` erhalten. Diese Dateien regelmäßig sichern.
3. Auf **jeden Computer, der eines der Spiele ausführt**, `leaderboard_client.lua` ins Hauptverzeichnis als `/leaderboard_client.lua` kopieren. Der Computer muss mit dem Ranglistencomputer über Rednet verbunden sein. Die Spielercomputer am Pokertisch und die Blackjack-Mirror-Computer benötigen die Datei nicht; sie gehört auf den jeweiligen Spielleiter-Computer.
4. Die jeweilige Spieldatei mit der entsprechenden angepassten Version aus `games` ersetzen. Bestehende Einstellungen wie Modemseiten, Monitornamen, ATM-Kennung und Poker-Spielercomputer-IDs danach prüfen und gegebenenfalls aus der bisherigen Datei übernehmen. Alle übrigen Dateien und Spielstände der vorhandenen Installation beibehalten.

| Spiel | Angepasste Datei | Ziel auf dem Spielcomputer |
| --- | --- | --- |
| Texas Poker | `games/poker/poker_table.lua` | Bisherige `poker_table.lua` des Tisches |
| Roulette | `games/roulette/roulette.lua` | Bisherige `roulette.lua` |
| Slot Machine | `games/slots/slot_machine_wired.lua` | Bisherige `slot_machine_wired.lua` |
| Blackjack MP | `games/blackjack_mp/game.lua` | `/blackjackMP/game.lua` |
| Blackjack Solo | `games/blackjack_solo/solo.lua` | `/solo.lua` auf jedem Solo-Computer |

Dateien können bei unterstützter Minecraft-/CC:Tweaked-Version vom Windows-Explorer in das offene Computerterminal gezogen werden. Vor dem Ersetzen eine Kopie der bisherigen Spieldatei erstellen. Bereits laufende Runden zuerst beenden und keine unklaren Bankbuchungen durch einen Programmwechsel unterbrechen. Starte die Spiele danach wie bisher; bei Solo bleiben beispielsweise `solo host` und `solo client` erhalten. Ein späteres Spiele-Update kann die angepasste Datei überschreiben und muss erneut integriert werden.

## Bedeutung und Aktualisierung

- Ein Gewinn bzw. eine Niederlage wird nach dem **Nettoergebnis der Runde** gezählt: Auszahlung minus Einsatz. Null ist ein Unentschieden. Die Gewinnrate ist `Siege / (Siege + Niederlagen)`; Unentschieden zählen zur Spielanzahl, aber nicht in den Nenner. Bei noch keiner Entscheidung steht `--`.
- `TOTAL` ist der addierte Nettogewinn aus allen erfassten Spielen, nicht das Bankguthaben. `BAL` ist der zuletzt vom jeweiligen Spiel abgefragte oder aus bestätigten Buchungen berechnete Bankstand. Andere Banktransaktionen werden erst bei einer erneuten Abfrage sichtbar. Bei Poker liegen gekaufte Chips vorübergehend außerhalb des Bankguthabens; sie sind nicht Teil von `BAL`. Ein unbekannter Stand wird als `?` angezeigt.
- Erfasst werden neue Runden nach Installation der angepassten Spiele. Alte Spielstände und frühere Ergebnisse werden nicht automatisch importiert. Ist kein Diskettenname gesetzt, wird `Card` angezeigt; die ID bleibt sichtbar.
- Das Spiel speichert Ereignisse ohne PIN in `/leaderboard_outbox` und sendet sie im laufenden Betrieb ungefähr jede Sekunde erneut, bis die Rangliste sie gespeichert und bestätigt hat. War das Netzwerk oder der Ranglistencomputer kurz offline, werden ausstehende Ereignisse nach Wiederverbindung nachgeliefert, solange der Spielcomputer wieder läuft. Die Rangliste erkennt Wiederholungen und zählt sie nicht doppelt.
- Ein Spiel mit fehlgeschlagener oder nicht bestätigter Auszahlung wird nicht als erfolgreich abgerechnete Runde gemeldet. Bei Stromausfall oder Neustart genau zwischen Bankbuchung, Spielstand und Statistik-Speicherung kann eine Runde fehlen; Bankjournal und Spielstand bleiben für die Klärung maßgeblich. Verändere oder lösche weder Outbox noch Ranglistendateien während des Betriebs.

Die Rangliste überträgt keine PIN. Rednet-Nachrichten sind jedoch nicht verschlüsselt oder authentifiziert: Die Anzeige ist öffentlich und nur für ein vertrauenswürdiges Netzwerk geeignet. Für eine zusätzliche Einschränkung können in `leaderboard.lua` unter `trustedComputers` die Computer-IDs der Spielcomputer eingetragen werden, z. B. `{ [6840] = true, [7000] = true }`. Die ID des Ranglistencomputers lässt sich zusätzlich in jeder `leaderboard_client.lua` bei `LEADERBOARD_ID` eintragen, damit nur dessen Bestätigungen angenommen werden. Die Bank-ID 6829 ist nicht automatisch die ID des Ranglistencomputers.

## Prüfung

`tests/test_leaderboard.lua` prüft mit simulierten CC:Tweaked-Schnittstellen die Summen, Duplikaterkennung, Kontostände, Seitennavigation und Detailansicht. Die Integration benötigt zusätzlich einen praktischen Test auf den verbundenen Minecraft-Computern mit den vorhandenen Spielen und der Bank.
