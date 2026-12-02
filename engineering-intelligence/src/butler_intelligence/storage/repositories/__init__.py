"""Repository pattern: business logic depends on these classes, never on SQL."""

from .candidates import CandidateRepository
from .evaluations import EvaluationRepository
from .experiences import ExperienceRepository
from .knowledge import KnowledgeRepository
from .reflections import ReflectionRepository

__all__ = [
    "CandidateRepository",
    "EvaluationRepository",
    "ExperienceRepository",
    "KnowledgeRepository",
    "ReflectionRepository",
]
