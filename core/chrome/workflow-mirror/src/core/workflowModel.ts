import { z } from 'zod';
import rawModel from '@/models/workflow-recognizer.json';

/**
 * Runtime for the workflow recognizer trained in mlOps/ (butler_ml/recognizer.py).
 * The model is a small naive Bayes table; scoring here must stay line-for-line equal
 * to `_score_exported` in mlOps/tests/test_pipeline.py. A parity fixture enforces it.
 */
export const WorkflowModelSchema = z.object({
  modelId: z.string().min(1),
  version: z.literal(1),
  kind: z.literal('multinomial_nb'),
  trainedOn: z.string(),
  otherClass: z.string().min(1),
  threshold: z.number().min(0).max(1),
  classes: z
    .array(
      z.object({
        id: z.string().min(1),
        name: z.string().min(1),
        logPrior: z.number(),
        logLikelihood: z.record(z.string(), z.number()),
      }),
    )
    .min(2),
});

export type WorkflowModel = z.infer<typeof WorkflowModelSchema>;

export type Score = Readonly<{ classId: string; name: string; confidence: number }>;

export type Recognition = Readonly<{
  workflowId: string;
  /** Sentence-case name, ready to show. */
  name: string;
  confidence: number;
}>;

/** Fewer distinct sites than this is too little to name anything. */
export const MIN_SITES_TO_RECOGNIZE = 2;

export function featurize(sites: readonly string[]): ReadonlyMap<string, number> {
  const features = new Map<string, number>();
  const bump = (key: string) => features.set(key, (features.get(key) ?? 0) + 1);
  sites.forEach((site) => bump(`u:${site}`));
  sites.slice(1).forEach((site, i) => bump(`b:${sites[i]}>${site}`));
  return features;
}

/** Highest-scoring class and its softmax probability. */
export function score(model: WorkflowModel, sites: readonly string[]): Score {
  const features = featurize(sites);
  const scores = model.classes.map((cls) => {
    let s = cls.logPrior;
    features.forEach((count, name) => {
      const ll = cls.logLikelihood[name];
      if (ll !== undefined) s += count * ll;
    });
    return s;
  });
  const top = Math.max(...scores);
  const total = scores.reduce((sum, s) => sum + Math.exp(s - top), 0);
  const best = scores.indexOf(top);
  const cls = model.classes[best]!;
  return { classId: cls.id, name: cls.name, confidence: 1 / total };
}

export function sentenceCase(name: string): string {
  const [first = '', ...rest] = name.split(' ');
  return [first, ...rest.map((w) => w.toLowerCase())].join(' ');
}

/** Names the workflow, or returns null when Butler should stay quiet about it. */
export function recognize(model: WorkflowModel, sites: readonly string[]): Recognition | null {
  if (new Set(sites).size < MIN_SITES_TO_RECOGNIZE) return null;
  const best = score(model, sites);
  if (best.classId === model.otherClass || best.confidence < model.threshold) return null;
  return { workflowId: best.classId, name: sentenceCase(best.name), confidence: best.confidence };
}

/** The bundled model. A malformed file fails closed: Butler simply names nothing. */
export const BUNDLED_MODEL: WorkflowModel | null = (() => {
  const parsed = WorkflowModelSchema.safeParse(rawModel);
  return parsed.success ? parsed.data : null;
})();
