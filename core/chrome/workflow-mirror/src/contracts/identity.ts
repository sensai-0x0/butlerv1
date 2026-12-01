/**
 * How Butler for Mac recognises this extension. Mirrors shared/bridge/identity.json.
 *
 * The manifest `key` pins the extension ID for unpacked dev and prod builds alike, so the
 * Mac app can list it in the native-messaging `allowed_origins` without a manual paste.
 * Only the public half is committed; the private key (.keys/, gitignored) is needed
 * only to pack a .crx.
 */
export const EXTENSION_PUBLIC_KEY =
  'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA6RiPOkzn25b+y+MbG6bfEdVn+mytJAsb2TXLPi+kyltwRcqP70l4EB1rZzmWLgopj+tn9khDMHfSsqslKmW4FMunAVIvK1FhKyRBjVqSOmLpiQz7V9FU3qnf5cjHqGcZn1GRzJnHSsZXlTB5SWS7Klp75r+15EviaHTPlBTsB/9DCJp6pki+6LOkHvpjx4+kOZJyvyTsiEH/Mat5jkG+EPftWk4QId1RMrq2XfMe3FssB0N+6ZVCPjQH5JRBjiArHp2nm0SuulwXUoKh6LyqGGeyPvzSASou4vy/2EpCfTBQ+8iAdlsgpUJyf0RuNU3R5TjzM1BBlVvl9sUlPkjczwIDAQAB';

export const BUTLER_EXTENSION_ID = 'copcmgjiilhjekhdfafomgmflmjddaoj';

export const BUTLER_EXTENSION_ORIGIN = `chrome-extension://${BUTLER_EXTENSION_ID}/`;
