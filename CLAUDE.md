# CLAUDE.md

このファイルは、Claude Code (claude.ai/code) がこのリポジトリで作業する際のガイドです。

回答は日本語で行うこと。CLAUDE.md およびソースコード中のコメントも日本語で記述すること。

## 概要

Visual Studio Marketplace 拡張機能向けに shields.io バッジを配信する ASP.NET Core の Web サービス。
ルート形式: `GET /{badgeType}/{itemName}.{svg|png}` — 公開ドキュメントページは `wwwroot/index.html`。

ドキュメントの構成:

| ファイル | 言語 | 対象読者 |
| --- | --- | --- |
| `README.md` | **英語** | OSS の利用者。GitHub の既定表示になるので英語 |
| `README.ja.md` | 日本語 | 同内容の日本語版。相互にリンクしてある |
| `CLAUDE.md` (これ) | 日本語 | 実装者 |
| `terraform/README.md` | 日本語 | インフラ運用者 |

**README を変更したら両方の言語を揃えること。** 片方だけ直すと乖離する。
それ以外のドキュメントとコード中のコメントは日本語で書く。

## ビルドとテスト

```
dotnet build                                      # ソリューション: Web プロジェクト + テスト
dotnet test                                       # ユニットテスト 148 件 (約 30 秒)
dotnet test --filter FullyQualifiedName~RatingStar
dotnet watch run --project VSMarketplaceBadges.csproj   # ローカル開発
```

- ターゲットは `net10.0` (LTS、2028年11月まで)。リポジトリルートに `VSMarketplaceBadges.sln` と
  `VSMarketplaceBadges.csproj` の両方があるため、Web プロジェクトだけを対象にするコマンドでは
  明示的にプロジェクトを指定する必要がある (`dotnet publish VSMarketplaceBadges.csproj`)。
  指定しないと MSBuild が曖昧さでエラーになる。
- Web プロジェクトのルートが**リポジトリルートそのもの**なので、既定の `**/*.cs` グロブは
  テストプロジェクトまで巻き込んでしまう。`VSMarketplaceBadges.csproj` の
  `<Compile Remove="tests/**" />` がそれを防いでいるので、削除しないこと。
- `launchSettings.json` は gitignore されているため、`dotnet run` は
  **http://localhost:5000 のみ**にバインドする。ローカルに HTTPS ポートはなく、
  結果として `UseHttpsRedirection` は何もしない。
- このマシンの dotnet CLI は日本語で出力する (`ビルドに成功しました。`)。

## バージョンの比較

`VSMarketplaceItem` が表示するバージョンは `Utility/SemanticVersionComparer.cs` で選ぶ。
semver の優先順位規則 (数値部はセグメントごとの数値比較、プレリリース < 正式版、ビルドメタデータは無視) に従い、
数値部が semver として解釈できないバージョンが混ざった場合のみ序数の文字列比較にフォールバックする。

## 修正してはいけないスペルミス

これらのタイプミスは名前空間・ファイル名・DI 登録に組み込まれている。リネームすると全参照に
波及するため、ついでに「修正」せず、そのまま正確に合わせること:

- `Shileds` (`Shields` ではない) — `IShiledsIoService`, `ShiledsIoService`
- `Midlewares/` ディレクトリに `VSMarketplaceBadges.Middlewares` 名前空間が入っている
  (ディレクトリ名と名前空間が異なる)
- `BadgeValuConverterExtentions.cs`

## ロギング

Serilog は `appsettings.json` からではなく `Program.cs` で手書き設定している。そのため
ASP.NET Core が通常使う `Logging:LogLevel` セクションはここでは無効。設定項目は
`Serilog:MinimumLevel` (または環境変数 `Serilog__MinimumLevel`) で、既定値は Development で
`Debug`、それ以外では `Information`。

シンクは環境によらず stdout の 1 本だけ。Lambda は stdout をそのまま
CloudWatch Logs に転送するため、アプリ側は AWS SDK を持たない。保持期間とコストは
CloudWatch のロググループ側 (`terraform/main.tf`) で制御する。

`SelfLog` は Serilog 内部の障害を stderr に出力する。フォーマッタ例外などを黙って
握りつぶさないために入れている。

## 上流障害時のフォールバック

`BadgeController` は Marketplace API と shields.io の呼び出しをそれぞれ try で囲み、
どちらが落ちても `wwwroot/unavailable.{svg,png}` を 200 で返す。README に貼られたバッジが
壊れた画像アイコンにならないようにするため。同梱物すら読めないときだけ 503。

- 同梱バッジは shields.io で実際に生成したものをそのまま置いてある (見た目を本物と揃えるため)。
  差し替えるときは `https://img.shields.io/badge/VS%20Marketplace-unavailable-lightgrey.{svg,png}` から取り直す。
- `FallbackBadgeService` は Singleton で、起動時に一度だけ wwwroot から読んでメモリに持つ。
  フォールバックが要る場面は上流障害中なので、そこでディスクを触らせない。
- フォールバック時は `Cache-Control` を 60 秒に上書きする。既定の 3600 秒のままだと、
  上流が復旧しても最大 1 時間 CloudFront に unavailable バッジが残り続ける。
- `ToBadgeValue` は意図的に try の外に置いてある。ここでの例外は自前ロジックの不具合なので、
  フォールバックで覆い隠さず 500 として表に出す。

## キャッシュはプロセス内メモリ

`Services/UpstreamCache.cs` が専用の `MemoryCache` を持ち、`Startup.cs` で Singleton 登録している。
Redis は 2022-06 に削除済み。キャッシュは Lambda の実行環境ごとに持ち、実行環境が作り直されれば消える。

| 対象 | キー | 中身 | 有効期限 |
| --- | --- | --- | --- |
| Marketplace | `itemName` を小文字にしたものだけ (バッジタイプは含まない) | 計算済みの `VSMarketplaceItem` (オブジェクトのまま) | 10 分 |
| shields.io | バッジ URL 全体 (クエリ文字列を含む) | 画像 | 最長 1 日 (12 時間アクセスが無ければ失効) |

- **上限 200MB には、値だけでなくキー文字列 (UTF-16 で 1 文字 2 バイト) と管理領域 (1 件 512 バイトと
  見積もる) も数える。** shields.io のキーには利用者が送るクエリの値がそのまま入り、URL は最大 8KB
  近くになる。値だけを数えると、長いクエリを大量に送られたときに上限がメモリ使用量の上限にならない。
  Lambda のメモリは 1024MB で、実測の使用量は 180MB 前後。上限を超える分は入れずに捨てる。
  このとき `MemoryCache` は圧縮も起動し、上限の 5% ぶんの既存エントリを古い順に追い出す。
  長いキーで埋められると正規のエントリも押し出されるが、上流へ取りに行き直すだけで表示は壊れない。
- Marketplace のキーは `itemName` を小文字にそろえたもの。Marketplace は ID の大文字・小文字を
  区別しないので、そろえないと同じ拡張機能を別々に取りに行ってしまう。
- クエリの長さで弾くことはしない。`logo=data:image/svg+xml;base64,...` のように、正規の利用でも
  数 KB になるため。
- `SizeLimit` を設定した `MemoryCache` は、サイズを指定せずにエントリを追加すると例外を投げる。
  そのため DI 共有の `IMemoryCache` は使わず専用のインスタンスを持ち、追加は `UpstreamCache.Set` の
  1 か所に限っている。直接 `MemoryCache` を触らないこと。
- 値は参照のまま返すので、呼び出し側で書き換えないこと。
- Marketplace の生の応答は数十 KB あるので保存しない。
- 取得の時点でスライディング期限が延びるので、ヒット時に何かを呼び直す必要はない。
- 2026-10 までは `IDistributedCache` を使っており、その実体は `AddMvc()` が副作用で登録した
  `MemoryDistributedCache` だった (当時のドキュメントは「未登録でキャッシュ呼び出しはすべて失敗する」と
  誤っていた)。いまは `AddMvc` をやめて `AddControllers` だけにしてある。`UpstreamCache` の登録を消すと
  コントローラーの生成で失敗して**全バッジが 500** になる (フォールバックより手前)。
  `StartupServicesTests` がこれを、`UpstreamCacheSizeTests` が上限の数え方を検査する。

## バッジタイプの追加

新しいバッジタイプには 5 箇所の連動した編集が必要。1 つでも欠けるとバッジが静かに壊れる:

1. `Entity/BadgeType.cs` — `[EnumMember(Value="kebab-case")]` を付けた enum メンバー。
   ルートバインドは `CustomEnumConverter` を経由し、`EnumMember` をキーにする。文字列が
   一致しない場合は `BadgeType.Unknown` (→ 400) にフォールバックする。
2. `Entity/BadgeRequest.cs` — subject 定数と、`BadgeType` セッターの switch への case 追加。
   subject は URL エンコード済みのリテラル (例: `Visual%20Studio%20Marketplace`)。
3. `Utility/BadgeValuConverterExtentions.cs` — `ToBadgeValue` への case 追加。`default` は例外を投げる。
   値に含まれる `-` と `_` は `ShiledsIoService.EscapeBadgeValue` が shields.io 用に二重にするので、
   ここでエスケープしないこと (二重になる)。一方 subject の定数はエスケープ済みで書く (`trending--daily`)。
4. `wwwroot/index.html` — 公開ドキュメントページの `#results` に
   `<li class="badge-card" data-type="kebab-case">見出し</li>` を追加。中身はスクリプトが組み立てる。
5. `terraform/functions/path-filter.js` — `BADGE_TYPES` への追加 (後述のパスフィルタ)。
   これは Terraform で反映するもので、`master` マージのデプロイでは更新されない。
   **マージ前に `terraform apply` しておく**こと。忘れると新バッジは本番だけ 404 になる。

`BadgeTypeBindingTests` が全 `BadgeType` を列挙し、手順 1〜3 が不完全なら失敗する。手順 4 は
`DocPageTests`、手順 5 は `CloudFrontPathFilterTests` が検査する。追加後は必ず `dotnet test` を実行すること。
この作業には `/add-badge-type` スキルを使う。

## エッジのパスフィルタ (CloudFront Functions)

`terraform/functions/path-filter.js` が viewer-request で動き、アプリが応答しうるパス以外を
エッジで 404 にする。推測パスのスキャン (`/config.zip` など) は URL が毎回異なりキャッシュに
当たらないため、素通しすると全件 Lambda に抜けて同時実行数の上限 1000 を使い切る
(2026-10-07 に 2 秒間で 3,226 件届き、1,980 件がスロットルされた)。

- 許可するのは `STATIC_PATHS` (wwwroot のファイル) と、1 段目が `BADGE_TYPES` に一致するパスだけ。
- **拡張子では絞らない。** `ImageExt` に無い拡張子 (`.jpg` など) や拡張子なしのパスでも
  アプリは既定の SVG を 200 で返しており、実際に README で使われている (1 日 1 万件超)。
  これは `ImageExt` に `CustomEnumConverter` が付いておらず、標準の `EnumConverter` で変換に
  失敗すると初期値 `Svg` のまま残るため (`[ApiController]` が無いので 400 にもならない)。
  中身と Content-Type はどちらも SVG で一致しており表示は壊れていない。**意図的に現状維持**としており、
  PNG に寄せたり 400 にしたりすると既存利用者のバッジが変わる・壊れる。shields.io 側も
  JPG は返さない (`raster.shields.io` はどの拡張子でも PNG)。
- wwwroot にファイルを足したら `STATIC_PATHS` にも足す。`CloudFrontPathFilterTests` が突き合わせる。
- WAF のレート制限は月 $6 程度かかるので採用していない。

## コーディング規約

- private フィールドはアンダースコア接頭辞なしの小文字始まり (`private readonly ILogger logger;`)。
- 外部への HTTP は `Startup.cs` で Polly のリトライ/タイムアウトポリシー付きに登録した
  型付き `HttpClient` を経由する。新しい外部呼び出しも `HttpClient` を直接 new せず同じ方式で追加する。
  ポリシーは `RetryPolicy()` / `PerAttemptTimeoutPolicy()` に切り出してあるので、両クライアントで共有すること。
- コメント (`//` と XML ドキュメントコメントの両方) は日本語で書く。

## Native AOT は採用しない

.NET 10 移行時に検討したが見送った。**ASP.NET Core MVC は Native AOT に非対応**で、
[対応しているのは Minimal API のみ](https://learn.microsoft.com/en-us/aspnet/core/fundamentals/native-aot?view=aspnetcore-10.0)。
このアプリは `AddControllers` / `[FromRoute]` / `[FromQuery]` のモデルバインド /
`ImageOutputFormatter : OutputFormatter` / `ObjectResult` と MVC に深く依存しているため、
AOT 化はリクエスト処理層の全面書き換えになる。

得られるのはコールドスタートの短縮だが、バッジは CloudFront に 1 時間キャッシュされ
(ヒット時 20〜30ms)、コールドスタートに当たる利用者は稀。Lambda の実行費用も無料枠内で $0。
SnapStart を切ったのと同じ理由で、書き換えのリスクに見合わない。

## SnapStart は意図的に無効

一度有効にして実測したうえで切った。理由はコスト:

- 効果はコールドスタート 2405ms → 1923ms (**-482ms**) にとどまった。SnapStart は初期化の
  やり直しを省くだけで、.NET のティアード コンパイルまでは肩代わりしない。
- 費用は**スナップショット 1 本 (1024MB) あたり月 $3.90**。SnapStart は発行済みバージョン
  ごとに保管料がかかるため、デプロイのたびに積み上がる。5 バージョンで月 $19.50 相当。
- 実行分 (GB-秒・リクエスト) は無料枠内で $0。つまり Lambda の費用はほぼ全額が保管料だった。
- バッジは CloudFront に 1 時間キャッシュされ、コールドスタートに当たる利用者は稀
  (キャッシュヒット時は 20〜30ms)。482ms のために月 $4〜20 は見合わない。

再検討するなら、`deploy-lambda.yml` のバージョン掃除が効いていることと、メモリを下げて
スナップショットを小さくすることを併せて評価すること。

## タイムアウトの予算 (3 か所が連動)

Lambda では待機時間がそのまま課金される。以下は 1 つだけ変えてはいけない:

| 層 | 値 | 場所 |
| --- | --- | --- |
| 外部 HTTP 1 呼び出し (ハードキャップ) | 10 秒 | `Startup.cs` の `CallTimeout` (`TotalTimeoutPolicy` と `HttpClient.Timeout`) |
| 1 リクエスト最悪 | 30 秒 | Marketplace 10×2 + shields.io 10 |
| Lambda | 35 秒 | `terraform/variables.tf` の `lambda_timeout` |
| CloudFront オリジン応答 | 40 秒 | `terraform/variables.tf` の `origin_read_timeout` |

`VSMarketplaceService.LoadVsmItemDataFromApi` は失敗時に `CoreRequest` をもう一度呼ぶため、
Marketplace 側は shields.io 側の 2 倍かかる。予算を計算するときはこれを忘れないこと。

Polly のポリシーは `TotalTimeoutPolicy` → `RetryPolicy` → `PerAttemptTimeoutPolicy` の順に
登録して外側から重ねる。`PerAttemptTimeoutPolicy` が投げる `TimeoutRejectedException` は
`HttpRequestException` ではないので、`RetryPolicy` の `.Or<TimeoutRejectedException>()` を
外すとタイムアウトがリトライされずそのまま 500 になる。

**Polly だけでは予算は守られない。** ポリシーが効くのは応答ヘッダーを受け取るまでで、
応答本文の読み込みは HttpClient 本体が行うためポリシーの外になる。そこを打ち切るのは
`HttpClient.Timeout` (既定 100 秒) だけなので、両クライアントに `CallTimeout` を設定してある。
2026-10-20 に上流が本文の途中で止まり、ログを 1 行も出さないまま Lambda が 35 秒で
タイムアウトした。`HttpClientTimeoutTests` が本文の止まる上流を模して検査する
(打ち切りを実際に待つので、このテストだけで約 30 秒かかる)。

## デプロイ

インフラは `terraform/` に Terraform で定義してある。手順・フラグ・ロールバックは
`terraform/README.md` を参照。

配信経路は `vsmarketplacebadges.dev` (Route 53) → CloudFront → Lambda。DNS は Gandi から
Route 53 へ移管済みで、apex は CloudFront への ALIAS。

**変数の既定値が稼働中の状態そのもの**なので、`terraform plan` は差分ゼロが正常。
`enable_custom_domain` / `manage_dns` は段階移行のために用意したフラグで、**false に倒すと
証明書とホストゾーンが消えてバッジ配信もメールも止まる**。plan に
`aws_route53_zone.main[0] will be destroyed` が出たら apply しないこと。

切り戻しは **Lambda エイリアス (`live`) の版戻し**で行う。

```
aws lambda update-alias --function-name vsmarketplace-badges --name live --function-version <前の版>
```

即時に反映される。`deploy-lambda.yml` が直近 3 世代を残すので 1〜2 世代前まで戻せる。

- 作業はフィーチャーブランチで行い、PR を作成する。`master` へ直接コミットしないこと。
- **バージョンは `VERSION` ファイルの `major.minor` + 自動採番の `patch`。**
  major / minor を上げたいときは `VERSION` を書き換える (例: `3.0` → `3.1`)。patch は同じ minor の
  既存タグの最大値 + 1 を CI が計算するので、手で決めない。`VERSION` には patch を書かないこと
  (4 要素のタグになるのでワークフローが弾く)。
  バージョンは `-p:Version=` でアセンブリにも埋め込まれる。
- **Release はデプロイが成功したときだけ作られる。** `master` マージ → デプロイ完走 → タグと
  Release を作成し `lambda.zip` を添付する。途中で失敗すればタグも Release も残らない。
  ドキュメントだけの変更では `paths-ignore` でワークフロー自体が走らないので、意味のない
  バージョンは積み上がらない。
- PR では `.github/workflows/test.yml` が動く (ビルド・テスト・publish のみ、デプロイしない)。
  これが無いと Dependabot の PR が未検証のままマージされてしまう。AWS の資格情報は使わないので
  OIDC の権限も与えていない。
- `master` への push で `.github/workflows/deploy-lambda.yml` が動く。
  **`master` へのマージは本番デプロイに等しい。**
  publish → ZIP → `update-function-code` → バージョン発行 → `live` エイリアス付け替え →
  古いバージョンの掃除 → CloudFront 無効化。
  認証は **OIDC** (`vars.AWS_DEPLOY_ROLE_ARN`)。長期アクセスキーは使わないので、
  `permissions: id-token: write` を消すとロールを引き受けられなくなる。
- **ドキュメントだけの変更ではデプロイが走らない** (`paths-ignore`)。`**/*.md` や `LICENSE`
  など成果物に入らないファイルが対象。`wwwroot/**` は ZIP に同梱されるので除外していない。
  コードとドキュメントを同時に変えた場合は通常どおり走る。
- CloudFront は Lambda の **`live` エイリアス**を向いている。`$LATEST` は公開経路ではなく、
  SnapStart も効かない。デプロイでエイリアスを付け替えるのを飛ばすと、コードを更新しても
  配信内容が変わらない。
- 認証は **OIDC** のみ。長期アクセスキーは使わない (App Runner 撤去時に IAM ユーザーごと削除済み)。
- アクションは **SHA で固定**する。タグは書き換え可能なので、`@v4` のような参照はアクション
  提供者が侵害されたときに任意のコードを CI で実行させてしまう。このワークフローは OIDC で
  デプロイ権限を持つロールを引き受けるため、影響が大きい。新しいアクションを足すときも
  `uses: owner/repo@<40桁SHA> # vX.Y.Z` の形にすること。
  固定したままだと古い版に塩漬けになるので、追随は `.github/dependabot.yml` に任せている。
- **Dependabot は monthly + グループ化。** PR のマージは本番デプロイと Release の作成を伴うので、
  頻度と PR 数がそのまま運用コストになる。アクションは 1 PR にまとめ、NuGet は Serilog 系と
  テスト系に分けてある。脆弱性修正は interval に関係なく即座に PR が来るため、weekly に
  しても安全性は変わらない (判断の経緯は `dependabot.yml` のコメント)。
- **ターゲットフレームワークを上げるときは、Dependabot が同梱する .NET SDK の版を確認する。**
  同梱 SDK より新しいターゲット (例: SDK 10 系しか無いのに `net12.0`) のプロジェクトは検出されず、
  パッケージの更新 PR が来なくなる。ジョブは成功扱いで、ログに `NETSDK1045` が出るだけなので気付きにくい。
  追いついていなければ `global.json` に `sdk` (と `rollForward: latestFeature`) を書く。Dependabot は
  指定された SDK をインストールしてから検出する (ZipConvertCustomerBarCode で net11.0 を対象に実証済み)。
  いまは全プロジェクトが `net10.0` で問題ないので `global.json` は置いていない。パッケージの版
  (例: `Microsoft.Extensions.*` 11.0.0) を上げるだけならこの制約は関係しない。

