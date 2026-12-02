"""Tokenization and Okapi BM25 scoring (pure Python, deterministic)."""

from __future__ import annotations

import math
import re
from collections import Counter
from collections.abc import Sequence

TOKEN_RE = re.compile(r"[a-z0-9]+")
MIN_TOKEN_LEN = 2
MAX_QUERY_TOKENS = 64
BM25_K1 = 1.2
BM25_B = 0.75

STOPWORDS = frozenset(
    {
        "a",
        "an",
        "and",
        "are",
        "as",
        "at",
        "be",
        "but",
        "by",
        "can",
        "do",
        "for",
        "from",
        "has",
        "have",
        "how",
        "i",
        "if",
        "in",
        "into",
        "is",
        "it",
        "its",
        "me",
        "my",
        "no",
        "not",
        "of",
        "on",
        "or",
        "our",
        "please",
        "should",
        "so",
        "that",
        "the",
        "their",
        "then",
        "there",
        "these",
        "this",
        "to",
        "us",
        "was",
        "we",
        "what",
        "when",
        "where",
        "which",
        "who",
        "will",
        "with",
        "you",
        "your",
    }
)


def tokenize(text: str) -> list[str]:
    return [t for t in TOKEN_RE.findall(text.lower()) if len(t) >= MIN_TOKEN_LEN and t not in STOPWORDS]


def query_terms(text: str) -> list[str]:
    seen: dict[str, None] = {}
    for token in tokenize(text):
        seen.setdefault(token, None)
    return list(seen)[:MAX_QUERY_TOKENS]


def bm25_scores(query: Sequence[str], documents: Sequence[Sequence[str]]) -> list[float]:
    """Score each tokenized document against the query terms."""
    if not documents or not query:
        return [0.0] * len(documents)
    n_docs = len(documents)
    avg_len = sum(len(d) for d in documents) / n_docs or 1.0
    doc_freq: Counter[str] = Counter()
    for doc in documents:
        doc_freq.update(set(doc))
    scores: list[float] = []
    for doc in documents:
        tf = Counter(doc)
        length_norm = BM25_K1 * (1 - BM25_B + BM25_B * len(doc) / avg_len)
        score = 0.0
        for term in query:
            freq = tf.get(term, 0)
            if not freq:
                continue
            idf = math.log(1 + (n_docs - doc_freq[term] + 0.5) / (doc_freq[term] + 0.5))
            score += idf * (freq * (BM25_K1 + 1)) / (freq + length_norm)
        scores.append(score)
    return scores
