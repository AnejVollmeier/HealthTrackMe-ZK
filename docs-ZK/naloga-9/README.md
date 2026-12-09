# Naloga 9 – Programske metrike in GQM

## 1. GQM in povezava z Nalogo 7

| Element cilja GQM    | Opredelitev                                                                                  |
| -------------------- | -------------------------------------------------------------------------------------------- |
| **Namen**            | Oceniti strukturne dejavnike tveganja za napake in določiti prednostne dele kode za pregled. |
| **Težava / atribut** | Zahtevnost kode ter morebitno tveganje napak ob spremembah.                                  |
| **Predmet**          | Produkcijska Kotlin koda Spring Boot API-ja HealthTrackMe-ZK.                                |
| **Zorni kot**        | Razvijalec in presojevalec kakovosti.                                                        |

| Vprašanje                                                       | Metrike                                                              | Ustreznost vprašanja in metrike                                                                |
| --------------------------------------------------------------- | -------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| **V1:** Katere metode imajo največjo ciklomatično kompleksnost? | MCC metod                                                            | Neposredno pokaže izmerjeno zahtevnost kontrolnega toka.                                       |
| **V2:** Kje sta največja obseg kode in zahtevnost metod?        | SLOC datotek, WMC razredov, vsota in maksimum MCC funkcij po razredu | Omogoča primerjavo po datotekah oziroma razredih; SLOC **ni** izmerjen posebej za vsak razred. |
| **V3:** Kateri razredi so najbolj povezani z drugo kodo?        | CBO, dodatno RFC                                                     | CBO meri sklopljenost po definiciji orodja; RFC opisuje odzivni nabor, ne samo sklopljenosti.  |
| **V4:** Kateri razredi imajo najglobljo hierarhijo dedovanja?   | DIT                                                                  | Neposredno meri globino verige JVM-nadrazredov.                                                |

## 2. Orodja, način izračuna in omejitve

| Metrika  | Orodje in način izračuna                                                                                                                                                                                                                         |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **LOC**  | detekt: število znakov nove vrstice + 1; vključuje prazne vrstice in komentarje.                                                                                                                                                                 |
| **SLOC** | detekt: neprazne obrezane vrstice, ki se ne začnejo s `//`, `/*`, `*/` ali `*` (hevristika orodja).                                                                                                                                              |
| **LLOC** | detekt: logične vrstice po algoritmu njegovega izvoza.                                                                                                                                                                                           |
| **MCC**  | detekt: njegova različica McCabejeve ciklomatične kompleksnosti; upošteva vejitve, zanke, logične operatorje, `catch`, veje `when`, Elvisov operator in nekatere klice z lambdami. Ni identična vsaki implementaciji formule `V(G) = E − N + 2`. |
| **WMC**  | CKJM: število deklariranih **JVM-metod**, vsaka z utežjo 1; zajema tudi konstruktorje, getterje, setterje in generirane Kotlinove metode.                                                                                                        |
| **CBO**  | CKJM: število različnih povezanih razredov v uniji vhodnih in izhodnih povezav; vključuje tudi povezave prek dedovanja in bajtne kode ter nekatere zunanje knjižnice.                                                                            |
| **RFC**  | CKJM: število različnih lastnih in neposredno zaznanih klicanih metod; brez tranzitivnega raziskovanja celotnega klicnega grafa.                                                                                                                 |
| **DIT**  | CKJM: število JVM-nadrazredov do `Object`; neposredni potomec ima DIT = 1.                                                                                                                                                                       |

## 3. Rezultati in ravni tveganja

### V1 – Ciklomatična kompleksnost metod

| MCC   | Tveganje    | Število metod | Delež od 196 |
| ----- | ----------- | ------------: | -----------: |
| 1–10  | Nizko       |           187 |      95,41 % |
| 11–20 | Zmerno      |             5 |       2,55 % |
| 21–50 | Visoko      |             4 |       2,04 % |
| > 50  | Zelo visoko |             0 |       0,00 % |

| Metoda                                            | MCC | Tveganje |
| ------------------------------------------------- | --: | -------- |
| `HealthDetectiveService.generateInsightWithRules` |  35 | Visoko   |
| `UserService.updateUser`                          |  32 | Visoko   |
| `HealthEntryService.updateHealthEntry`            |  28 | Visoko   |
| `HealthShieldService.buildDailyPoints`            |  21 | Visoko   |
| `ExportUtil.generateHealthSummary`                |  17 | Zmerno   |
| `HealthEntryService.upsertSyncedVitals`           |  15 | Zmerno   |
| `HealthEntryService.getVitalsHistory`             |  15 | Zmerno   |
| `MedicineService.updateMedicine`                  |  12 | Zmerno   |
| `MedicineController.undoDoseToday`                |  11 | Zmerno   |

**Odgovor V1:** Največjo kompleksnost ima `generateInsightWithRules` (35), sledijo `updateUser` (32), `updateHealthEntry` (28) in `buildDailyPoints` (21). To so prednostni kandidati za pregled in dodatne teste, ne dokaz dejanskih napak. Mediana MCC je 2, povprečje 3,71. Veljavnih je **196 vrednosti MCC**; 41 deklaracij brez telesa in `SecurityConfig.addCorsMappings` so označene z **N/A**. Izvorni MCC prav tako ne zajame vseh getterjev in konstruktorjev.

### V2 – Obseg in zahtevnost razredov

Skupni obseg kode: **5.982 LOC**, **4.816 SLOC**, **3.772 LLOC**.

| Največje izvorne datoteke   | SLOC |
| --------------------------- | ---: |
| `HealthDetectiveService.kt` |  645 |
| `UserService.kt`            |  284 |
| `HealthEntryService.kt`     |  223 |
| `HealthShieldService.kt`    |  220 |
| `MedicineService.kt`        |  168 |

| Razred                   | Funkcije z veljavnim MCC | Vsota MCC | Največji MCC |
| ------------------------ | -----------------------: | --------: | -----------: |
| `HealthDetectiveService` |                       23 |       124 |           35 |
| `HealthEntryService`     |                        9 |        69 |           28 |
| `UserService`            |                       15 |        69 |           32 |
| `MedicineController`     |                        9 |        54 |           11 |
| `HealthShieldService`    |                        7 |        45 |           21 |

**Odgovor V2:** `HealthDetectiveService.kt` ima največji obseg (645 SLOC), `HealthDetectiveService` pa tudi največjo vsoto izvornega MCC (124). Najvišje vrednosti **CKJM WMC** imajo `User` (96), `HealthEntry` (66) in `HealthEntryDto` (63), predvsem zaradi generiranih metod podatkovnih razredov. Vsota MCC **ni** CKJM WMC; SLOC je merjen po datotekah, zato razrednega SLOC ni mogoče zanesljivo določiti iz teh podatkov.

### V3 in V4 – CK-metrike razredov

| Razred                   |    WMC |    CBO |     RFC |   DIT |
| ------------------------ | -----: | -----: | ------: | ----: |
| `HealthDetectiveService` |     33 | **44** | **193** |     1 |
| `User`                   | **96** |     28 |     111 |     1 |
| `FriendshipService`      |     17 |     27 |      93 |     1 |
| `HealthShieldService`    |      9 |     27 |      79 |     1 |
| `UserService`            |     25 |     26 |     148 |     1 |
| `HealthEntryService`     |     18 |     17 |     155 |     1 |
| `MedicineService`        |     19 |     19 |     106 |     1 |
| `HealthEntry`            |     66 |     11 |      80 |     1 |
| `HealthEntryDto`         |     63 |      5 |      71 |     1 |
| `JwtAuthFilter`          |      5 |     16 |      43 | **3** |

**Odgovor V3:** Najbolj sklopljen je `HealthDetectiveService` (CBO 44); ima tudi največji RFC (193). To nakazuje smiselnost pregleda njegovih povezav in odgovornosti.

**Odgovor V4:** Najgloblje dedovanje ima `JwtAuthFilter` (DIT 3): `JwtAuthFilter → OncePerRequestFilter → GenericFilterBean → Object`. Deset enumov in anonimni `TypeReference` imajo DIT 2, preostalih 100 razredov DIT 1.

### Orientacijski pragovi CK-metrik

| Priporočilo (strogi `<`) | Pod mejo | Enako meji | Nad mejo |
| ------------------------ | -------: | ---------: | -------: |
| WMC < 15                 |       68 |          3 |       41 |
| CBO < 10                 |       86 |          0 |       26 |
| RFC < 10                 |       21 |         11 |       80 |
| DIT < 5                  |      112 |          0 |        0 |

## 5. Dokazila in ponovitev analize

| Dokazilo                      | Pot                                                                       |
| ----------------------------- | ------------------------------------------------------------------------- |
| Tehnično preverjanje          | [TEHNICNO-PREVERJANJE.txt](dokazila/TEHNICNO-PREVERJANJE.txt)             |
| Izvirne meritve FAZE 2        | [Dokazila](dokazila/faza-2-20261209-195448/)                              |
| Izvirna analiza GQM FAZE 3    | [Analiza GQM](dokazila/faza-3-20261209-201555/ANALIZA-GQM.txt)            |
| Ponovljene meritve FAZE 2     | [Dokazila](dokazila/faza-2-rocno-preverjanje/)                            |
| Ponovljena analiza GQM FAZE 3 | [Dokazila](dokazila/faza-3-rocno-preverjanje/)                            |
| Skripti za ponovitev          | [Meritve](dokazila/verify-tools.ps1) · [GQM](dokazila/analyze-phase3.ps1) |

## 6. Viri

1. Pavlič, L. (2026). _Merjenje kakovosti – Metrike, projektne in procesne metrike, programske produktne metrike_. Gradivo predavanj ZK, UM FERI, zlasti str. 24–25, 41–61 in 71–83.
2. Beranič, T. (2018). _Identifikacija pomanjkljive kode na osnovi mejnih vrednosti programskih metrik_. Doktorska disertacija, Univerza v Mariboru (povzeto v gradivu, str. 61).
3. [Naloga 7 – Model kakovosti](../naloga-7/README.md).
4. [Naloga 8 – Presoja kakovosti](../naloga-8/README.md).
5. [detekt – dokumentacija](https://detekt.dev/).
6. [CKJM-extended – izvorna koda in dokumentacija](https://github.com/mjureczko/CKJM-extended).
