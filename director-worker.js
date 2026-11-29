/* director-worker.js — calcule le prochain trio hors du thread principal (aucune saccade pendant les animations) */
importScripts('pieces.js', 'director.js');
self.onmessage = e => {
  const { id, grid, ctx, count } = e.data;
  let pieces;
  try { pieces = Director.generate(grid, ctx, { budgetMs: 140, maxEval: 60, count: count || 3 }); }
  catch (err) { pieces = Pieces.generate(grid, Math.random, count || 3); }
  self.postMessage({ id, pieces, info: Director.lastInfo });
};
