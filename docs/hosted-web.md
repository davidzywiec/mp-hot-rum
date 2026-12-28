# Host the Web game

The CloudFormation template creates a private, versioned S3 bucket and a
CloudFront distribution with origin access control. The default CloudFront
hostname works over HTTPS. For a custom hostname, provide a matching ACM
certificate in `us-east-1` and create a DNS alias or CNAME to the distribution.

## Create the hosting resources

Use an AWS CLI profile authorized to create the stack. The resources incur AWS
usage charges. Run from the repository root.

```bash
aws cloudformation deploy --template-file infra/web-hosting.yml --stack-name hotrum-web
aws cloudformation describe-stacks --stack-name hotrum-web --query 'Stacks[0].Outputs'
```

To use a custom hostname, add `--parameter-overrides
SiteDomain=play.example.com CertificateArn=arn:aws:acm:us-east-1:ACCOUNT:certificate/ID`
to the deploy command. Use the certificate ARN for your hostname. Point DNS to
the `CloudFrontHostname` output once the distribution is ready.

## Publish a release

First configure the game endpoint using [the WSS guide](hosted-wss.md). Export
the Web build with the matching Godot Web templates, then publish it using the
bucket name from the stack outputs and a unique release ID.

```bash
mkdir -p "Web Export"
godot4 --headless --path . --export-release "Web (Browser)" "Web Export/index.html"
python3 scripts/deploy/publish_web.py --bucket BUCKET_NAME --release RELEASE_ID --game-url wss://ws.example.com/game
```

The publisher uploads assets under a release directory before switching the
root launcher. It writes a manifest after all assets upload and checks the
manifest and object metadata before activating an existing release. The
launcher supplies the game URL to the browser. Open the
`SiteUrl` stack output, join the Lobby, and start a Game. Check the browser
network panel for a successful WebSocket upgrade to the game host.

For rollback, activate a previously uploaded release with its original game
URL. The release files remain available in the bucket.

```bash
python3 scripts/deploy/publish_web.py --bucket BUCKET_NAME --release PREVIOUS_RELEASE --game-url wss://ws.example.com/game --activate-only
```

CloudFront may take time to distribute configuration changes. The launcher uses
`no-store` and versioned assets use a long cache lifetime. Keep old releases
until rollback is no longer needed. The bucket is retained if the stack is
deleted, so remove it separately when decommissioning the site.
