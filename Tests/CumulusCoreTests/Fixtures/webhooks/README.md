# Webhook signature fixtures (ADR 0072, #441)

Test vectors from outside Cumulus, so `WebhookSignatureTests` does not only
check Cumulus against itself. Every file was written by the command shown,
never by an editor: the payloads hold exact bytes (no trailing newline in
the Stripe payload, CRLF at the end of both SendGrid payloads, non-ASCII
text), and changing one byte breaks its vector. The tests read the files
through `#filePath`; `Package.swift` excludes `Fixtures/` from the target.

Made on 2026-12-16 on macOS with Ruby 3.3.6 and OpenSSL 3.6.3.
`$SCRATCH` is a scratch directory outside the repository.

## Stripe (stripe-ruby 19.6.2)

The gem, installed outside the repository:

```sh
gem install stripe -v 19.6.2 --install-dir "$SCRATCH/gems" --no-document
```

The payload (`\xc3\xa9` and friends are UTF-8 for `é`, `—`, `✓`; the
newlines are `\n`; no trailing newline):

```sh
printf '{\n  "id": "evt_cumulus_441",\n  "object": "event",\n  "type": "customer.subscription.updated",\n  "data": {"object": {"description": "Caf\xc3\xa9 r\xc3\xa9sum\xc3\xa9 \xe2\x80\x94 \xe2\x9c\x93"}}\n}' > stripe-payload.json
```

The two headers, secret `whsec_test_cumulus_441` (and
`whsec_test_cumulus_441_old` for the rolled secret), `t = 1765843200`:

```sh
GEM_HOME="$SCRATCH/gems" ruby -rstripe -e 't = 1765843200; payload = File.binread("stripe-payload.json"); sig = Stripe::Webhook::Signature.compute_signature(Time.at(t), payload, "whsec_test_cumulus_441"); old = Stripe::Webhook::Signature.compute_signature(Time.at(t), payload, "whsec_test_cumulus_441_old"); File.binwrite("stripe-header.txt", Stripe::Webhook::Signature.generate_header(Time.at(t), sig)); File.binwrite("stripe-header-two-secrets.txt", "t=#{t},v1=#{old},v1=#{sig}")'
```

Cross-check without the gem; both MACs agreed with the gem's
(`61fcd532…b5fdee` and `a41915c1…e001b3`):

```sh
{ printf '%s.' 1765843200; cat stripe-payload.json; } | openssl dgst -sha256 -hmac whsec_test_cumulus_441
{ printf '%s.' 1765843200; cat stripe-payload.json; } | openssl dgst -sha256 -hmac whsec_test_cumulus_441_old
```

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `stripe-payload.json` | 158 | `fcf854358c42d230ca6af0e6a9823e0e0fbbcbe5892ac28dc2cf00be65af26bf` |
| `stripe-header.txt` | 80 | `459f34b60cb55f3e40a7d48bab4a326c1abd284eae814228e8f5c9263fa222dd` |
| `stripe-header-two-secrets.txt` | 148 | `7fdefd9d80bf00f25c8be7bb76407b6efcba34a4ea6a54f2d06b17ad10182439` |

## SendGrid, the gem's own fixture (sendgrid-ruby 6.7.0)

`spec/fixtures/event_webhook.rb` at tag `6.7.0`, downloaded to a scratch
directory:

```sh
curl -sSfL -o "$SCRATCH/sg-dl/event_webhook.rb" https://raw.githubusercontent.com/sendgrid/sendgrid-ruby/6.7.0/spec/fixtures/event_webhook.rb
ruby -rjson -e 'load ARGV[0]; STDOUT.binmode; STDOUT.write Fixtures::EventWebhook::PAYLOAD' "$SCRATCH/sg-dl/event_webhook.rb" > sendgrid-gem-payload.bin
```

`PAYLOAD` is Ruby `to_json` of one event followed by `"\r\n"`. The fixture's
`PUBLIC_KEY`, `FAILING_PUBLIC_KEY`, `SIGNATURE`, `FAILING_SIGNATURE` and
`TIMESTAMP` are string constants in `WebhookSignatureTests.swift`.
`SIGNATURE` has a high S value (s > n/2); the test asserts that.

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `sendgrid-gem-payload.bin` | 327 | `ef3e4606385ea6adbc55fceb6117cf2784040cf145a010e5ef4afc2bc7c70452` |

## SendGrid, an OpenSSL-made pair

The private key stayed in the scratch directory and is not committed.
ECDSA signing is randomised: running the signing command again gives a
different signature that is just as valid. The timestamp is `1765843200`.
`base64` ends each `.b64` file with a newline; the tests trim it.

```sh
openssl ecparam -name prime256v1 -genkey -noout -out "$SCRATCH/sslkey/key.pem"
openssl pkey -in "$SCRATCH/sslkey/key.pem" -pubout -outform DER | base64 > openssl-public-key.b64
printf '[{"email":"reader@example.test","event":"open","note":"Gr\xc3\xbc\xc3\x9fe \xe2\x80\x94 na\xc3\xafve","sg_event_id":"cumulus-441"}]\r\n' > openssl-payload.bin
ts=1765843200
{ printf '%s' "$ts"; cat openssl-payload.bin; } | openssl dgst -sha256 -sign "$SCRATCH/sslkey/key.pem" | base64 > openssl-signature.b64
```

Checked with OpenSSL before committing (`Verified OK`):

```sh
openssl pkey -in "$SCRATCH/sslkey/key.pem" -pubout -out "$SCRATCH/sslkey/pub.pem"
base64 -d -i openssl-signature.b64 > "$SCRATCH/sslkey/sig.der"
{ printf '%s' "$ts"; cat openssl-payload.bin; } | openssl dgst -sha256 -verify "$SCRATCH/sslkey/pub.pem" -signature "$SCRATCH/sslkey/sig.der"
```

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `openssl-payload.bin` | 106 | `8e735ab166d282aae33b8b0cb7f191682839d6919681fa93b2ab3b273816d011` |
| `openssl-public-key.b64` | 125 | `53550e2104d5245280635303f368a760769cca4909decb291e68c9f3e4ec250e` |
| `openssl-signature.b64` | 97 | `1460b2ebdf9f37ae8023dfa67129a2549c99c8077b465af631b8b8302a2bb220` |
