# Naloga 10 – Vzpostavitev SonarQube v cevovodu

## 1. Izbira različice SonarQube

Za statično analizo kode v projektu **HealthTrackMe-ZK** sem izbral **SonarQube Cloud** (brezplačni paket za javne repozitorije). Razlogi za izbiro:

- repozitorij gostuje na GitHubu (`AnejVollmeier/HealthTrackMe-ZK`) in že uporablja **GitHub Actions**,
- ni potrebe po postavljanju in vzdrževanju lastnega strežnika z javnim dostopom,
- neposredna podpora za **Maven (Java/Kotlin)** ter samodejni uvoz obstoječih poročil **JaCoCo** o pokritosti kode s testi,
- podpora za **secretless (OIDC)** avtentikacijo brez potrebe po ročnem shranjevanju dolgotrajnih žetonov v GitHub Secrets.

## 2. Konfiguracija na SonarQube Cloud

1. Povezal sem svoj GitHub račun in namestil aplikacijo **SonarQubeCloud** izključno za repozitorij `AnejVollmeier/HealthTrackMe-ZK`.
2. Ustvaril sem brezplačno organizacijo s ključem `anejvollmeier` in uvozil projekt s ključem `AnejVollmeier_HealthTrackMe-ZK`.
3. V nastavitvah projekta (_Administration → Analysis Method_) sem izklopil _Automatic Analysis_ in izbral analizo preko **GitHub Actions** z vklopljeno možnostjo **secretless analysis (OIDC)**.

| Parameter                           | Vrednost                                   |
| ----------------------------------- | ------------------------------------------ |
| Platforma                           | SonarQube Cloud (`https://sonarcloud.io`)  |
| Organizacija (`sonar.organization`) | `anejvollmeier`                            |
| Ključ projekta (`sonar.projectKey`) | `AnejVollmeier_HealthTrackMe-ZK`           |
| Način analize                       | GitHub Actions (CI-based, secretless OIDC) |

## 3. Vključitev v obstoječi CI cevovod

Analizo sem vključil v obstoječi cevovod [backend-ci.yml](../../.github/workflows/backend-ci.yml), ki se sproži ob vsakem `push` in `pull_request` dogodku na vejo `main` (ter ročno preko `workflow_dispatch`).

V datoteko `.github/workflows/backend-ci.yml` so bile dodane naslednje spremembe:

1. **Dovoljenja za OIDC (`permissions`):** dodani `contents: read` in `id-token: write`.
2. **Celotna Git zgodovina:** pri `actions/checkout@v4` dodan parameter `fetch-depth: 0`, ki ga SonarQube potrebuje za zaznavanje nove kode in avtorjev sprememb.
3. **Predpomnjenje paketov:** dodano predpomnjenje `~/.sonar/cache` z `actions/cache@v4`.
4. **OIDC avtentikacija:** dodan korak `SonarSource/sonarqube-auth-action@v1.2`, ki samodejno pridobi začasni žeton ter posreduje `organization` in `project-key`.
5. **Zagon analize po gradnji in testih:** po obstoječem koraku `./mvnw -B clean verify` (ki prevede Kotlin/Java kodo, izvede vse teste enot in generira JaCoCo XML poročilo) se izvede korak za SonarQube analizo:

```yaml
- name: Authenticate with SonarQube Cloud
  uses: SonarSource/sonarqube-auth-action@v1.2
  id: auth

- name: Run SonarQube analysis
  run: >-
    ./mvnw -B org.sonarsource.scanner.maven:sonar-maven-plugin:sonar
    -Dsonar.host.url=https://sonarcloud.io
    -Dsonar.organization=${{ steps.auth.outputs.organization }}
    -Dsonar.projectKey=${{ steps.auth.outputs.project-key }}
    -Dsonar.coverage.jacoco.xmlReportPaths=target/site/jacoco/jacoco.xml
```

## 4. Preverjanje delovanja in rezultati prve analize

Po oddaji sprememb na vejo `main` (commit `2283232`, zagon **Backend CI Pipeline #14**) se je cevovod uspešno zaključil (**Success**, čas izvajanja `3m 5s`). V povzetku zagona je bila potrjena uspešna _SonarQube Secretless analysis_, rezultati pa so se prikazali na nadzorni plošči SonarQube Cloud.

| Metrika (Overall code)            | Rezultat                      |
| --------------------------------- | ----------------------------- |
| Obseg analizirane kode            | ~5k vrstic kode               |
| Pokritost s testi (JaCoCo)        | **29,5 %**                    |
| Podvajanje kode (Duplications)    | **2,3 %**                     |
| Odprte težave (Issues)            | **0**                         |
| Security rating                   | **A** (0 težav)               |
| Security review rating (Hotspots) | **A** (0 hotspotov)           |
| Reliability rating                | **A** (0 težav)               |
| Maintainability rating            | **A** (0 težav)               |
| Quality Gate                      | _Not computed_ (prva analiza) |
