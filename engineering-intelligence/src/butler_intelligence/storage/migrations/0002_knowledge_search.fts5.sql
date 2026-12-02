CREATE VIRTUAL TABLE IF NOT EXISTS knowledge_fts USING fts5 (
    knowledge_id UNINDEXED,
    title,
    body,
    scope,
    tokenize = 'porter unicode61'
);
