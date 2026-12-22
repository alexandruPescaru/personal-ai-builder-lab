# Product management skills integration

## Source

Reuse and evaluate the skills from [Dean Peters' Product-Manager-Skills](https://github.com/deanpeters/Product-Manager-Skills) as a reference library for the Personal AI Builder Lab.

The upstream project currently organizes its skills across the product lifecycle:
- **Determine** — strategy, market and business context.
- **Discover** — problem discovery and customer understanding.
- **Define** — hypotheses, experiments and positioning.
- **Develop** — PRDs, stories, prioritization, roadmaps and delivery planning.
- **Deliver** — launch, channels, pricing, activation, retention and lifecycle management.
- **Drive** — stakeholders, decision rights and influence.

It describes three skill types: component, interactive and workflow skills. Preserve this distinction when integrating skills into the Lab.

## Planned integration

1. Inventory the upstream skill catalog and map high-value skills to the Lab's PM and agent workflows.
2. Start with a small, high-value subset: problem framing, discovery interview preparation, assumption mapping, product strategy, PRD writing, prioritization, roadmap planning and experiment design.
3. Adapt skill interfaces to the Lab's agent contract and runtime conventions. Keep source attribution and provenance with each adapted skill.
4. Add a skill registry with source URL, upstream version/commit, license, local modifications, intended agent, inputs, outputs and evaluation criteria.
5. Add evaluations for factual grounding, explicit assumptions, evidence quality, decision traceability and output completeness.
6. Have the evaluator recommend skill selection based on task intent; do not load the entire catalog into every agent context.
7. Keep imported or adapted skill updates behind reviewed pull requests. Do not silently overwrite local customizations.

## License and reuse constraints

The upstream repository states that its content is licensed under **CC BY-NC-SA 4.0**. Its licensing notes say internal use in a for-profit workplace and loading skills into an AI-agent setup are permitted; distributing adaptations requires attribution and the same license. Selling or bundling the skills themselves into a paid offering requires written permission.

Before copying any upstream skill files into this repository:
- Review the upstream LICENSE and LICENSING.md at the exact revision being imported.
- Record the upstream commit SHA and retrieval date.
- Preserve author attribution and license notices.
- Keep adapted skill files under CC BY-NC-SA 4.0, with changes documented.
- Do not treat generated PM deliverables (such as PRDs or roadmaps) as adaptations of the skill itself.
- Recheck licensing before any public redistribution or commercial packaging.

This note records a planned integration. It does not import, copy or vendor upstream skill content.
