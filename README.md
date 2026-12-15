# Fusion: `@defer` fails with "No plan was found for the @defer fragment"

Minimal reproduction for a Hot Chocolate Fusion query-planner bug.
Tested with the Hot Chocolate packages 16.7.7 and 16.8.0-p.25 (target framework .NET 10); the composition is always done by the Nitro CLI 16.7.7.

```graphql
query SlugDeferName {
  productBySlug(slug: "table") {
    id
    ... @defer(label: "A") {
      name
    }
  }
}
```

The response is HTTP 200 with the error `Unexpected Execution Error`. Its `extensions.exception` (the gateway runs with `IncludeExceptionDetails`) is:

```
No plan was found for the @defer fragment at path '$.productBySlug'.
   at HotChocolate.Fusion.Planning.OperationPlanner.PlanIncrementalPlan(String operationId, IncrementalPlanDescriptor descriptor, Int32 incrementalPlanId, PlanningBudget budget, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Planning.OperationPlanner.RouteIncrementalPlans(String id, DeferSplitResult splitResult, PlanContextGraph contextGraph, PlanningBudget budget, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Planning.OperationPlanner.CreatePlan(String id, String hash, String shortHash, OperationDefinitionNode operationDefinition, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Execution.Pipeline.OperationPlanMiddleware.PlanOperation(RequestContext context, OperationDocumentInfo operationDocumentInfo, OperationDefinitionNode operation)
   ... (6 more frames, see results/16.7.7/catalog+reviews/2-slug-defer-name.response.txt)
```

In this repro the operation fails when all of this is true:

- the parent field (`Query.productBySlug`) is served by one subgraph only (`catalog`),
- every deferred field (`Product.name`) is served by that same subgraph,
- a second subgraph (`reviews`) also contributes to the type (`Product`).

The same operation works when only `catalog` is composed.

## Reproduce it

Needs a .NET SDK that can build `net10.0` (10 or newer), `jq`, `curl` and `unzip`.

1. Start the subgraphs and the gateway (stays running until Ctrl+C):

   ```sh
   ./scripts/start.sh
   ```

2. Open the GraphQL IDE (Nitro) of the gateway: <http://localhost:5100/graphql>

3. Run this operation (`operations/2-slug-defer-name.graphql`):

   ```graphql
   query SlugDeferName {
     productBySlug(slug: "table") {
       id
       ... @defer(label: "A") {
         name
       }
     }
   }
   ```

   Result: `Unexpected Execution Error`, with `No plan was found for the @defer fragment at path '$.productBySlug'.` in `extensions.exception`.

4. Run the other files in `operations/` to compare. `3-slug-defer-name-rating.graphql` defers the same `name` field plus `rating` and works.

To get the operation plan in the response, add the HTTP header `Fusion-Operation-Plan: 1` in the IDE. The plan is then in `extensions.fusion.operationPlan`.

Variants of step 1:

```sh
./scripts/start.sh Catalog                  # control: only catalog composed, the operation works
HC_VERSION=16.8.0-p.25 ./scripts/start.sh    # other Hot Chocolate package version
```

`start.sh` builds the projects, exports the subgraph schemas, composes `src/Gateway/gateway.far` with the Nitro CLI and starts the services: gateway 5100, catalog 5101, reviews 5102. Logs are in `.logs/`.

## Subgraphs

The two subgraphs, [Catalog](src/Catalog) and [Reviews](src/Reviews), use explicit `@lookup`, `@key` and `@shareable` directives. Both expose `productById(id: Int!)` for entity resolution.

`scripts/compose.sh` rewrites the port in the exported `schema-settings.json`.

Source schemas as exported by `schema export`, shortened: `schema { ... }`, scalar and directive definitions, descriptions and `@cost` are left out.

```graphql
# catalog                                          # reviews
type Query {                                       type Query {
  productById(id: Int!): Product                     productById(id: Int!): Product
    @shareable @lookup                                 @shareable @lookup
  productBySlug(slug: String!): Product            }
}
type Product @key(fields: "id") {                  type Product @key(fields: "id") {
  id: Int!                                           rating: Float!
  name: String!                                      id: Int!
  description: String!                             }
}
```

Full files: `src/<Subgraph>/schema.graphqls`. Composed schema per run: `results/<version>/<composition>/gateway.graphqls`.

## Run all operations with a script

```sh
./scripts/repro.sh                        # Hot Chocolate 16.7.7
HC_VERSION=16.8.0-p.25 ./scripts/repro.sh # other package version
```

The script does what `start.sh` does and sends every file in `operations/`
to the gateway with the `Fusion-Operation-Plan: 1` header.
It does that for these compositions:

- `catalog-only`: control
- `catalog+reviews`: shows the bug

Output in `results/<version>/`:

- `REPORT.md`: every operation with its result per composition, and the operation plan (JSON) wherever the gateway produced one
- `<composition>/summary.txt`, `<operation>.response.txt` (raw response), `<operation>.plan.json` (raw plan)

## Results

Outcomes and plans are the same with 16.7.7 and 16.8.0-p.25; only the plan format `version` field differs (`1.2.0` / `1.4.0`).
Full reports: [16.7.7](results/16.7.7/REPORT.md), [16.8.0-p.25](results/16.8.0-p.25/REPORT.md).

- **deferred**: answered in two parts
- **n/a**: the operation selects `rating`, which does not exist without `reviews` (validation error)

| # | Operation | `catalog-only` | `catalog+reviews` |
|---|---|---|---|
| 1 | [`productBySlug { id name }`](operations/1-eager.graphql) | ok | ok |
| 2 | [`productBySlug { id ... @defer { name } }`](operations/2-slug-defer-name.graphql) | deferred | **No plan was found** |
| 3 | [`productBySlug { id ... @defer { name rating } }`](operations/3-slug-defer-name-rating.graphql) | n/a | deferred |
| 4 | [`productBySlug { id ... @defer { rating } }`](operations/4-slug-defer-rating.graphql) | n/a | deferred |
| 5 | [`productById(id:) { id ... @defer { name } }`](operations/5-byid-defer-name.graphql) | deferred | deferred |

What the tables show:

- Operation 2 fails as soon as a second subgraph is composed.
- Operation 5 works: `productById` is served by both subgraphs.
- Operation 3 works. Its plan fetches `name` with a deferred lookup step in `catalog` (`productById(id:) { name }`), keyed by the `id` of the initial step. Operation 2 would need exactly such a step.
- The error is thrown while planning, so the failing operations have no operation plan.
- Side observation: in the `catalog+reviews` plan of operation 5, the initial part has a second step in `reviews` (`productById(id: 1) { id }`), and the deferred `catalog` step depends on that one. The `catalog-only` plan has no such step.

## Expected

Operation 2 is planned with further subgraphs composed the same way it is planned in `catalog-only`:
an initial step in `catalog`, then one deferred lookup step in `catalog` that fetches `name` by the product's `id`
(`productById(id:)`). Those plans are in `REPORT.md` under `catalog-only`.

The issue text for the Hot Chocolate repository is in [ISSUE.md](ISSUE.md).
