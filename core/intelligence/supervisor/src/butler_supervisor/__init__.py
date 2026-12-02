"""Butler Supervisor: governed metacognition for Butler's in-app AI (ADR-0007..0010).

Never imports `butler_intelligence` (engineering memory). May import `butler_runtime` as a library for
experiments; `butler_runtime` never imports this package.
"""

__version__ = "0.1.0"
