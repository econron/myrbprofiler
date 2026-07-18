# HeapProfileRunner

`heap_profile_runner` は、任意のRuby処理を
[Shopify heap-profiler](https://github.com/Shopify/heap-profiler) で計測し、
成果物の保存、tar.gz圧縮、任意ストレージへのアップロードを行うGemです。
Railsには依存せず、通常のRubyアプリケーションでも利用できます。

## 動作環境

- Ruby 3.2以上（MRI）
- `heap-profiler >= 0.7, < 1.0`

## インストール

Gemfileへ追加します。

```ruby
gem "heap_profile_runner"
```

その後、`bundle install` を実行してください。

## 基本利用

```ruby
require "heap_profile_runner"

result = HeapProfileRunner.run(name: "csv_import") do
  CsvImportService.call
end
```

`run` は、プロファイルの有効・無効にかかわらずブロックの戻り値を返します。
ブロック内の例外も握り潰さず、同じ例外を再送出します。

呼び出し単位で有効・無効を指定できます。

```ruby
result = HeapProfileRunner.run(name: "csv_import", enabled: true) do
  CsvImportService.call
end

result = HeapProfileRunner.run(name: "csv_import", enabled: false) do
  CsvImportService.call
end
```

無効時の `run` は `heap-profiler` をロードせず、検証後にブロックを直接実行します。

### 有効化の優先順位

1. `run` / `capture` の `enabled:`
2. `config.enabled`
3. `HEAP_PROFILE_ENABLED`
4. `false`

環境変数では `true`、`1`、`yes`、`on` を大文字・小文字を区別せずtrueとして扱います。
環境変数へフォールバックさせる場合、`config.enabled` は既定値の `nil` のままにしてください。

## 実行情報の取得

成果物情報も必要な場合は `capture` を利用します。

```ruby
execution = HeapProfileRunner.capture(
  name: "csv_import",
  metadata: { environment: "staging" }
) do
  CsvImportService.call
end

execution.value
execution.profiled?
execution.name
execution.output_path
execution.archive_path
execution.upload_result
execution.elapsed_seconds
execution.started_at
execution.finished_at
execution.metadata
```

無効時も `capture` はブロックを実行し、`profiled? == false`、成果物パスが `nil` の結果を返します。
ブロックが例外を送出した場合、`Execution` は返しません。

## 設定

```ruby
HeapProfileRunner.configure do |config|
  config.enabled = ENV["HEAP_PROFILE_ENABLED"] == "true"
  config.output_directory = "/tmp/heap-profiler"
  config.logger = Logger.new($stdout)
  config.archive = true
  config.delete_after_upload = true
  config.uploader = MyHeapProfileUploader.new
  config.metadata = { environment: "staging" }
  config.synchronize = true
  config.raise_on_postprocess_error = false
end
```

| 設定 | 既定値 | 説明 |
| --- | --- | --- |
| `enabled` | `nil` | `nil` の場合のみ環境変数へフォールバック |
| `output_directory` | Rails: `Rails.root/tmp/heap-profiler`、その他: `Dir.tmpdir/heap-profiler` | 成果物ルート |
| `logger` | `Rails.logger` または `Logger.new($stdout)` | 構造化イベントの出力先 |
| `archive` | `false` | 成果物ディレクトリをtar.gz化 |
| `delete_after_upload` | `false` | 成功したアップロード後にローカル成果物を削除 |
| `uploader` | `nil` | Procまたは `upload` を持つオブジェクト |
| `metadata` | `{}` | 全実行へ追加するJSON互換metadata |
| `synchronize` | `true` | 同一プロセス内の計測をMutexで直列化 |
| `raise_on_postprocess_error` | `false` | アーカイブ・アップロード・削除失敗を送出 |

テストなどで設定を初期化できます。

```ruby
HeapProfileRunner.reset_configuration!
```

グローバルmetadataと呼び出し時metadataが重複した場合、呼び出し時の値が優先されます。
metadataには、文字列またはSymbolのキーと、Hash、Array、String、有限の数値、Boolean、`nil`
のみを使用してください。

### Rails initializer

Gem本体はRailsをrequireしません。Railsが既にロードされていれば、`Rails.root` と
`Rails.logger` を既定値として利用します。

```ruby
# config/initializers/heap_profile_runner.rb
HeapProfileRunner.configure do |config|
  config.enabled = ENV["HEAP_PROFILE_ENABLED"] == "true"
  config.output_directory = Rails.root.join("tmp", "heap-profiler")
  config.logger = Rails.logger
  config.archive = true
end
```

## アップロード

Procを指定できます。

```ruby
HeapProfileRunner.configure do |config|
  config.uploader = lambda do |path:, context:|
    MyStorage.upload(path, context:)
  end
end
```

または、次のインターフェースを持つオブジェクトを指定します。

```ruby
class MyHeapProfileUploader
  def upload(path:, context:)
    # 任意のストレージへアップロード
  end
end
```

`context` には `name`、`started_at`、`finished_at`、`metadata` が含まれます。
`archive == true` ならtar.gz、その他の場合は成果物ディレクトリのパスが渡されます。
アップロードメソッドが例外を送出せず返った場合を成功とみなします。

### S3アップロード例

AWS SDKは利用側アプリケーションへ追加してください。このGemはAWS SDKへ依存しません。

```ruby
class S3HeapProfileUploader
  def initialize(client:, bucket:, prefix:)
    @client = client
    @bucket = bucket
    @prefix = prefix
  end

  def upload(path:, context:)
    key = File.join(
      @prefix,
      context.fetch(:name),
      File.basename(path)
    )

    File.open(path, "rb") do |file|
      @client.put_object(
        bucket: @bucket,
        key: key,
        body: file
      )
    end

    {
      bucket: @bucket,
      key: key
    }
  end
end
```

この例は `archive = true` と組み合わせ、アップロード対象を単一ファイルにしてください。

### ECSでの利用例

```ruby
HeapProfileRunner.configure do |config|
  config.enabled = ENV["HEAP_PROFILE_ENABLED"] == "true"
  config.archive = true
  config.delete_after_upload = true
  config.uploader = S3HeapProfileUploader.new(
    client: Aws::S3::Client.new,
    bucket: ENV.fetch("HEAP_PROFILE_BUCKET"),
    prefix: "heap-profiles/#{ENV.fetch('APP_ENV', 'unknown')}"
  )
end
```

`delete_after_upload` は、uploaderが設定され、アップロードが例外なく完了した場合だけ働きます。
失敗時は調査用にローカル成果物を残します。出力ルート自体は削除しません。

## エラー処理

- ブロックまたは `heap-profiler` の起動が失敗した場合、失敗イベントを記録して同じ例外を再送出します。
- ブロック失敗後のアーカイブ・アップロードは行いません。
- metadata書き込み失敗はwarningを記録し、常に業務処理の結果を優先します。
- アーカイブ・アップロード・削除失敗は、既定ではログを記録して業務処理の値を返します。
- `raise_on_postprocess_error = true` の場合、metadata以外の後処理例外を再送出します。
- アーカイブ失敗が非厳格モードの場合、設定されたuploaderへ未圧縮ディレクトリを渡します。

ログイベントは次のとおりです。

```text
heap_profile_started
heap_profile_completed
heap_profile_failed
heap_profile_upload_started
heap_profile_upload_completed
heap_profile_upload_failed
```

アーカイブ、metadata、削除の失敗やネストのスキップも個別イベントとして記録します。
業務データやmetadataはログへ展開しません。ただし例外メッセージには利用側コード由来の文字列が
含まれ得るため、例外メッセージ自体にも機密情報を含めないでください。

## 同時実行とネスト

既定では、同一Rubyプロセス内の `HeapProfiler.report` 区間をMutexで直列化します。
プロファイル中のネスト呼び出しはスレッドローカル状態で検出し、内側のブロックだけを実行します。

PumaのMutexは同一workerプロセス内でしか共有されません。複数worker、複数ECSタスク、
別プロセス間の排他制御は行いません。必要な場合は利用側でRedisロックなどを実装してください。

## セキュリティと本番利用上の注意

- `heap-profiler` 実行中はCPU、メモリ、ディスクI/Oへ追加負荷がかかります。
- 通常の全リクエストへ常時適用しないでください。
- 本番では専用ECSタスクや限定された処理で使うことを推奨します。
- 複数ECSタスク間の排他制御は行いません。
- プロファイル成果物にはStringなどの実データが含まれる可能性があります。
- ID、パスワード、Cookie、Authorizationヘッダー、アクセストークン、個人情報が
  成果物やユーザー指定metadataに含まれる可能性があります。
- S3のサーバー側暗号化、最小権限のアクセス制御、短いライフサイクル削除を利用してください。
- プロファイル成果物をCloudWatch Logsへ出力しないでください。
- 本番データを扱う場合は、成果物とmetadata双方のアクセス権限を十分に限定してください。

## ローカル解析

未圧縮の成果物ディレクトリを指定します。

```bash
bundle exec heap-profiler ./tmp/heap-profiler/example-profile
```

```bash
bundle exec heap-profiler \
  --retained-only \
  --max=100 \
  ./tmp/heap-profiler/example-profile
```

tar.gz化した場合は、安全な作業ディレクトリへ展開してから解析してください。

## 開発

```bash
bundle install
bundle exec rspec
bundle exec rubocop
```

SimpleCovの最低ラインは90%です。

## ライセンス

[MIT License](LICENSE)
