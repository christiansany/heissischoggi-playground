# Fusion: `@defer` fails with "No plan was found for the @defer fragment"

Minimal reproduction for a Hot Chocolate Fusion query-planner bug.
Targets .NET 10 and defaults to Hot Chocolate 16.7.7. An Aspire AppHost starts the services and composes the gateways from the live subgraph schemas using `HotChocolate.Fusion.Aspire`, following the [Fusion local development guide](https://chillicream.com/docs/fusion/local-development).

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

Needs a .NET SDK that can build `net10.0` (10 or newer). No Nitro CLI, schema export, Docker, or composition scripts are needed.

1. Run the Aspire AppHost (stays running until Ctrl+C):

   ```sh
   dotnet run --project src/AppHost
   ```

   Alternatively, open `heissischoggi-playground.slnx` in your IDE and start `AppHost`.

2. Open the GraphQL IDE (Nitro) of the gateway: <http://localhost:5100/graphql>. The Aspire dashboard at <http://localhost:15888> shows service status, endpoints and logs; the terminal prints its login link.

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

The AppHost runs both compositions side by side:

| Resource | GraphQL IDE | Composition |
|---|---|---|
| `gateway` | <http://localhost:5100/graphql> | Catalog + Reviews: shows the bug |
| `gateway-control` | <http://localhost:5110/graphql> | Catalog only: the same query works |
| `catalog` | <http://localhost:5101/graphql> | Catalog subgraph |
| `reviews` | <http://localhost:5102/graphql> | Reviews subgraph |

To compare, send the same query to `gateway-control`. It delivers `name` incrementally instead of failing.

To use the other Hot Chocolate package version:

```sh
dotnet run --project src/AppHost -p:HotChocolateVersion=16.8.0-p.25
```

## Aspire composition

[`src/AppHost/Program.cs`](src/AppHost/Program.cs) wires up the services:

- `AddNitroComposition()` registers Fusion's composition orchestrator.
- `WithGraphQLHttpEndpoint()` marks each subgraph for live schema extraction.
- `WithNitroComposition()` composes each gateway from its `WithReference()` subgraphs before starting it.
- Aspire supplies the allocated subgraph URLs automatically. The checked-in `schema-settings.json` files provide the source schema names and transport capabilities.

The gateways use separate generated archives in `src/Gateway/`: `gateway.far` and `catalog-only.far`. These files are ignored and regenerated on startup; no prebuilt archive is required. `FusionArchive` selects which archive a gateway loads.

After changing a subgraph's schema, rebuild its project and restart it from the Aspire dashboard. Aspire extracts the live schema again and recomposes the dependent gateways.

## Subgraphs

The two subgraphs, [Catalog](src/Catalog) and [Reviews](src/Reviews), use explicit `@lookup`, `@key` and `@shareable` directives. Both expose `productById(id: Int!)` for entity resolution.

Source schemas (shortened; download the full live schemas at each subgraph's `/graphql/schema.graphql` endpoint):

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

Saved composed schemas: `results/<version>/<composition>/gateway.graphqls`.

## Run all operations with a script

With the AppHost running, use a second terminal to capture results. This optional Bash script needs `jq`, `curl` and `unzip`:

```sh
./scripts/repro.sh
# If the AppHost was started with HotChocolateVersion=16.8.0-p.25:
HC_VERSION=16.8.0-p.25 ./scripts/repro.sh
```

The script sends every file in `operations/` to both running gateways with the `Fusion-Operation-Plan: 1` header. It does not build, start, stop, or compose services. `HC_VERSION` only labels the output directory; it must match the version used to start the AppHost.

Output in `results/<version>/`:

- `REPORT.md`: every operation with its result per composition, and the operation plan (JSON) wherever the gateway produced one
- `<composition>/summary.txt`, `<operation>.response.txt` (raw response), `<operation>.plan.json` (raw plan)

## Results

The committed results were captured before the Aspire migration, using Nitro CLI 16.7.7 for composition. Outcomes and plans were the same with Hot Chocolate 16.7.7 and 16.8.0-p.25; only the plan format `version` field differed (`1.2.0` / `1.4.0`). The AppHost now uses the matching Hot Chocolate package version for composition as well as execution.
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
