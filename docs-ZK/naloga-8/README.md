# Naloga 8 – Izvedba in poročanje presoje kakovosti

**Projekt:** HealthTrackMe-ZK  
**Datum meritev:** 6. 12. 2026

## 1. M1 – Funkcionalna pravilnost

**Karakteristika:** Funkcionalna primernost  
**Podkarakteristika:** Funkcionalna pravilnost

### Postopek

Z uporabo Flutter integracijskih testov smo v Microsoft Edge preverili šest ključnih funkcionalnosti aplikacije. Testi so se izvajali v izoliranem Docker okolju s sintetičnimi podatki.

### Rezultati

| Test       | Funkcionalnost                                     | Rezultat |
| ---------- | -------------------------------------------------- | -------- |
| FS-01-TP01 | Registracija, odjava in prijava                    | PASS     |
| FS-01-TP02 | Zavrnitev napačnega gesla                          | PASS     |
| FS-02-TP01 | Beleženje odmerka in ohranitev po osvežitvi strani | PASS     |
| FS-02-TP02 | Zavrnitev zdravila brez imena                      | PASS     |
| FS-03-TP01 | Pošiljanje in sprejem prijateljstva                | PASS     |
| FS-03-TP02 | Zavrnitev dodajanja samega sebe                    | PASS     |

**Izračun:** M1 = (6 / 6) × 100 % = **100 %**  
**Kriterij:** 100 % uspešnih testov  
**Ocena:** USTREZNO

### Omejitve

Preverjenih je bilo šest izbranih funkcionalnosti, ne celotna aplikacija. Google Chrome je bil zaradi omejitev Windows Security nadomeščen z Microsoft Edge.

**Dokazila:** [Rezultati M1](dokazila/htmzk8-57137106807b/m1.json) | [Ocena M1](dokazila/htmzk8-57137106807b/assessment.json)

---

## 2. M2 – Obnovljivost

**Karakteristika:** Zanesljivost  
**Podkarakteristika:** Obnovljivost

### Postopek

V izoliranem Docker okolju smo simulirali odpoved Spring Boot API-ja in PostgreSQL. Pred odpovedjo smo shranili testne podatke, po ponovnem zagonu pa preverili čas obnovitve, ohranitev podatkov in morebitne podvojitve.

### Rezultati

| Scenarij           | Čas obnove | Ohranjeni podatki | Podvojitve |
| ------------------ | ---------: | ----------------: | ---------: |
| Odpoved API-ja     |    11,67 s |     12/12 (100 %) |          0 |
| Odpoved PostgreSQL |     2,18 s |     12/12 (100 %) |          0 |

**Kriteriji:** Čas obnove ≤ 120 s, ohranitev podatkov 100 %, brez podvojitev.  
**Ocena:** USTREZNO

### Omejitve

Preverili smo odpovedi vsebnikov z ohranjenimi podatkovnimi volumni, ne izgube diska ali celotne baze. Čas smo merili od začetka ponovnega zagona do uspešne preveritve podatkov, zato ne vključuje celotnega trajanja izpada.

**Dokazila:** [Rezultati M2](dokazila/htmzk8-3e46ffab953a/m2.json) | [Ocena M2](dokazila/htmzk8-3e46ffab953a/assessment.json)

---

## 3. M3 – Zaupnost podatkov

**Karakteristika:** Varnost  
**Podkarakteristika:** Zaupnost

### Postopek

Ustvarili smo dva sintetična uporabnika z različnimi zdravstvenimi podatki. Preverjali smo, ali lahko uporabnik A dostopa do podatkov uporabnika B in obratno. Izvedli smo 16 nedovoljenih zahtev in 16 pozitivnih kontrol.

### Rezultati

| Kazalnik                   | Rezultat |
| -------------------------- | -------: |
| Pravilno zavrnjene zahteve |    10/16 |
| Nedovoljena razkritja      |        6 |
| Uspešnost zavračanja       |   62,5 % |

**Izračun:** M3 = (10 / 16) × 100 % = **62,5 %**  
**Kriterij:** 100 % pravilno zavrnjenih zahtev in 0 razkritij  
**Ocena:** NEUSTREZNO

Ugotovili smo, da lahko uporabnik dostopa do nekaterih tujih podatkov prek identifikatorja vira:

| API-operacija                   | Pričakovano | Dejansko |
| ------------------------------- | ----------- | -------- |
| `GET /medicines/{id}`           | 403         | 200      |
| `GET /medicines/{id}/adherence` | 403         | 200      |
| `GET /health-entries/{id}`      | 403         | 200      |

Pomanjkljivost se je pojavila v obeh smereh, kar predstavlja šest razkritij. Gre za težavo preverjanja lastništva podatkov (IDOR). Priporočamo dodajanje preverjanja avtorizacije na ravni posameznega vira.

### Omejitve

Preverjene so bile izbrane API-operacije. Meritev ne predstavlja celovitega varnostnega ali penetracijskega testiranja aplikacije.

**Dokazila:** [Rezultati M3](dokazila/htmzk8-3f8f7a0b9378/m3.json) | [Ocena M3](dokazila/htmzk8-3f8f7a0b9378/assessment.json)

---

## 4. M4 – Pristnost uporabnikov

**Karakteristika:** Varnost  
**Podkarakteristika:** Pristnost

### Postopek

Z dejanskimi HTTP-zahtevami smo preverjali prijavo uporabnikov in JWT-avtentikacijo. Izvedli smo tri veljavne in osem neveljavnih primerov, vključno z napačnim geslom, neaktivnim računom ter neveljavnimi in pretečenimi žetoni.

### Rezultati

| Skupina            | Uspešni testi | Uspešnost |
| ------------------ | ------------: | --------: |
| Veljavni primeri   |           3/3 |     100 % |
| Neveljavni primeri |           8/8 |     100 % |
| Skupaj             |         11/11 |     100 % |

**Izračun:** M4 = min(A+, A−) = min(100 %, 100 %) = **100 %**  
**Kriterij:** A+ = 100 % in A− = 100 %  
**Ocena:** USTREZNO

### Omejitve

Preverili smo izbrane postopke prijave in JWT-avtentikacije. Dejanska prijava prek Googla ni bila vključena v meritev.

**Dokazila:** [Rezultati M4](dokazila/htmzk8-7cf16d8b2567/m4.json) | [Ocena M4](dokazila/htmzk8-7cf16d8b2567/assessment.json)

---

## 5. M5 – Časovna odzivnost

**Karakteristika:** Učinkovitost delovanja  
**Podkarakteristika:** Časovna odzivnost

### Postopek

Z orodjem k6 smo izvedli petminutni obremenitveni test API-ja za pridobivanje zdravil. Testni uporabnik je imel tri aktivna zdravila. Obremenitev se je postopoma spreminjala med 5, 10 in 20 virtualnimi uporabniki ter se na koncu zmanjšala na 0.

### Rezultati

| Kazalnik                           | Izmerjeno | Kriterij     |
| ---------------------------------- | --------: | ------------ |
| 95. percentil odzivnega časa (p95) |  20,43 ms | < 1000 ms    |
| Neuspešne HTTP-zahteve             |       0 % | < 1 %        |
| Uspešna preverjanja                |     100 % | > 99 %       |
| Skupno število zahtev              |      3240 | Informativno |

**Ocena:** USTREZNO – vsi trije kriteriji so izpolnjeni.

### Omejitve

Meritev velja za izbrano API-operacijo v lokalnem testnem okolju. Ne predstavlja odzivnosti celotnega uporabniškega vmesnika ali vseh funkcionalnosti aplikacije.

**Dokazila:** [Rezultati M5](dokazila/htmzk8-dd0682c81f44/m5.json) | [Ocena M5](dokazila/htmzk8-dd0682c81f44/assessment.json)

---

## 6. Končna ocena kakovosti

| Karakteristika          | Metrike  | Ocena          |
| ----------------------- | -------- | -------------- |
| Funkcionalna primernost | M1       | **Ustrezno**   |
| Zanesljivost            | M2       | **Ustrezno**   |
| Varnost                 | M3 in M4 | **Neustrezno** |
| Učinkovitost delovanja  | M5       | **Ustrezno**   |

Tri od štirih izbranih karakteristik izpolnjujejo določene kriterije. **Varnost je neustrezna**, ker so testi M3 odkrili šest nedovoljenih razkritij zdravstvenih podatkov, čeprav je M4 uspešno preverila pristnost uporabnikov.

Vseh pet metrik je bilo izmerjenih v izoliranem okolju s sintetičnimi podatki. Mejne vrednosti po izvedbi meritev niso bile spremenjene.

## 7. Navodila za zagon testov

### M1 – Funkcionalna pravilnost

Za izvedbo šestih Flutter funkcionalnih testov:

```powershell
& .\tests\quality\run-quality.ps1 -Metric M1 -Run
```

Testiranje poteka v brskalniku Microsoft Edge. Preveri se šest funkcionalnosti aplikacije, vključno z ohranitvijo podatkov po osvežitvi strani.

### M2 – Obnovljivost

Za simulacijo odpovedi API-ja in PostgreSQL:

```powershell
& .\tests\quality\run-quality.ps1 -Metric M2 -Run
```

Izmeri se čas ponovne vzpostavitve delovanja, ohranitev podatkov in morebitne podvojitve zapisov.

### M3 – Zaupnost podatkov

Za preverjanje nedovoljenega dostopa do podatkov drugih uporabnikov:

```powershell
& .\tests\quality\run-quality.ps1 -Metric M3 -Run
```

Izvede se 16 nedovoljenih zahtev in 16 pozitivnih kontrol. Pri trenutni različici aplikacije pričakujemo šest neuspešnih varnostnih primerov.

### M4 – Pristnost uporabnikov

Za preverjanje prijave in JWT-avtentikacije:

```powershell
& .\tests\quality\run-quality.ps1 -Metric M4 -Run
```

Izvedejo se trije veljavni in osem neveljavnih avtentikacijskih scenarijev.

### M5 – Časovna odzivnost

Za izvedbo petminutnega obremenitvenega testa:

```powershell
& .\tests\quality\run-quality.ps1 -Metric M5 -Run
```

Orodje k6 izmeri odzivne čase API-ja, delež neuspešnih zahtev in uspešnost preverjanj.

## 8. Viri in dokazila

- [Naloga 7 – Specifikacija merjenja](../naloga-7/README.md)
- [ISO/IEC 25010:2023](https://www.iso.org/standard/78176.html) – model kakovosti.
- [ISO/IEC 25040:2024](https://www.iso.org/standard/83467.html) – postopek presoje kakovosti.
- Pavlič, L. (2026). _Standardni modeli kakovosti IT rešitev_. Gradivo predavanj, UM FERI.
- Pavlič, L. (2026). _Merjenje kakovosti – Metrike_. Gradivo predavanj, UM FERI.
- Merilni postopki in avtomatizirani testi projekta HealthTrackMe-ZK v `tests/quality/`.

Dokazila posameznih meritev so povezana neposredno pri M1–M5.
