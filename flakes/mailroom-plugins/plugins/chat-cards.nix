# The chat-cards plugin: the phone card scanner and the pack-reveal overlay
# (github:The-Company-Inc-Nerds/chat-cards, the flake input `chat-cards`).
#
# chat-cards is a Python program that takes every setting as a command-line
# flag and every secret as a `--...-file` flag, and keeps its state where
# `--state-dir` says: the upstream package runs unchanged, and this entry point
# only translates the plugin contract into its argv.
{
  mkPlugin,
  manifest,
  chatCardsPkg,
}:
mkPlugin {
  id = "chat-cards";
  inherit manifest;
  entry = ''
    # chat-cards reads these as defaults for its flags, and prefers a systemd
    # credential named like a secret over the flag that names a file. Whatever
    # the caller's environment held, the server gets exactly what the contract
    # says: its settings, and the secrets that are set.
    #
    # CHAT_CARDS_TOKEN_FILE and a credential named "token" are chat-cards' own
    # shared access token, which this plugin does NOT offer (no secret of the
    # manifest, no --token-file below): with it every page but /healthz
    # answers 401, the overlay URL mailroom hands to OBS cannot carry a token,
    # and the full-frame `cards` source would show that refusal on program
    # while the plugin reads "running".
    unset CREDENTIALS_DIRECTORY CARDSIGHTAI_API_KEY \
      CHAT_CARDS_HOST CHAT_CARDS_PORT CHAT_CARDS_STATE_DIR CHAT_CARDS_API_BASE CHAT_CARDS_SEGMENT \
      CHAT_CARDS_API_KEY_FILE CHAT_CARDS_TOKEN_FILE CHAT_CARDS_PRICECHARTING_TOKEN_FILE \
      CHAT_CARDS_REPORT_URL CHAT_CARDS_REPORT_TOKEN_FILE CHAT_CARDS_REPORT_TOKEN

    # Every value travels as ONE argument, `--flag=value`: a setting that
    # starts with "-" can then never be read as another flag.
    segment="$(setting .segment)"
    pack_size="$(setting_whole packSize)"
    rate_limit="$(setting .rateLimit)"
    pricing_period="$(setting .pricingPeriod)"
    pricing_listing_type="$(setting .pricingListingType)"
    pricing_limit="$(setting_whole pricingLimit)"
    pricing_statistic="$(setting .pricingStatistic)"
    bulk_value="$(setting .bulkValue)"
    report_url="$(setting .reportUrl)"

    args=(
      "--host=$MAILROOM_PLUGIN_HOST"
      "--port=$MAILROOM_PLUGIN_PORT"
      "--state-dir=$MAILROOM_PLUGIN_STATE"
      # An empty segment means what "auto" means to chat-cards: detect it.
      "--segment=$segment"
      "--pack-size=$pack_size"
      "--rate-limit=$rate_limit"
      "--pricing-listing-type=$pricing_listing_type"
      "--pricing-limit=$pricing_limit"
      "--pricing-statistic=$pricing_statistic"
      "--bulk-value=$bulk_value"
    )
    # An empty lookback or report URL is "not given": chat-cards then uses its
    # own lookback, and reports to nobody.
    if [ -n "$pricing_period" ]; then
      args+=("--pricing-period=$pricing_period")
    fi
    if [ -n "$report_url" ]; then
      args+=("--report-url=$report_url")
    fi
    if ! setting_is pricingFallbacks; then
      args+=(--no-pricing-fallbacks)
    fi
    if setting_is keepUnmatched; then
      args+=(--keep-unmatched)
    fi

    # The CardSight key is "required unless mock mode is on", which a manifest
    # cannot say (mailroom would refuse to start the plugin in mock mode while
    # a required secret is missing). chat-cards itself starts without a key and
    # only warns, and every scan then fails on stream. So the rule lives here:
    # no key and no mock mode is the operator's to correct, and the plugin says
    # so once instead of coming up useless.
    if setting_is mock; then
      args+=(--mock)
    elif ! secret_file api-key >/dev/null; then
      die "there is no CardSight API key: save the secret \"CardSight AI API key\", or turn the setting \"Mock mode\" on to rehearse without one"
    fi

    # A secret is named to chat-cards only when it is set: a flag that points
    # at a file that is not there stops the server at start. These three are
    # the manifest's secrets; a file of any other name in the secrets
    # directory is not read.
    for pair in api-key:--api-key-file pricecharting-token:--pricecharting-token-file \
      report-token:--report-token-file; do
      if path="$(secret_file "''${pair%%:*}")"; then
        args+=("''${pair#*:}=$path")
      fi
    done

    exec ${chatCardsPkg}/bin/chat-cards "''${args[@]}"
  '';
}
