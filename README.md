# Fusion: `@defer` fails with "No plan was found for the @defer fragment"

Minimal reproduction for a Hot Chocolate Fusion query-planner bug.
Targets .NET 10 and defaults to Hot Chocolate 16.7.7. An Aspire AppHost starts the services and composes the gateways from the live subgraph schemas using `HotChocolate.Fusion.Aspire`, following the [Fusion local development guide](https://chillicream.com/docs/fusion/local-development).

```graphql
query DeferName {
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
    ... (remaining frames omitted)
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

3. Run this operation (`operations/2-defer-name.graphql`):

   ```graphql
    query DeferName {
     productBySlug(slug: "table") {
       id
       ... @defer(label: "A") {
         name
       }
     }
   }
   ```

   Result: `Unexpected Execution Error`, with `No plan was found for the @defer fragment at path '$.productBySlug'.` in `extensions.exception`.

4. Run the other files in `operations/` to compare. `1-eager.graphql` requests `name` without deferring it and works. `3-defer-name-rating.graphql` defers the same `name` field plus `rating` and also works.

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

## Results

The behavior below was reproduced with Hot Chocolate 16.7.7 and 16.8.0-p.25.

- **deferred**: answered in two parts
- **n/a**: the operation selects `rating`, which does not exist without `reviews` (validation error)

| # | Operation | `catalog-only` | `catalog+reviews` |
|---|---|---|---|
| 1 | [`productBySlug { id name }`](operations/1-eager.graphql) | ok | ok |
| 2 | [`productBySlug { id ... @defer { name } }`](operations/2-defer-name.graphql) | deferred | **No plan was found** |
| 3 | [`productBySlug { id ... @defer { name rating } }`](operations/3-defer-name-rating.graphql) | n/a | deferred |

What the table shows:

- Operation 2 fails as soon as a second subgraph is composed.
- Operation 3 works. Its plan fetches `name` with a deferred lookup step in `catalog` (`productById(id:) { name }`), keyed by the `id` of the initial step. Operation 2 would need exactly such a step.
- The error is thrown while planning, so the failing operations have no operation plan.

## Expected

Operation 2 is planned with further subgraphs composed the same way it is planned in `catalog-only`:
an initial step in `catalog`, then one deferred lookup step in `catalog` that fetches `name` by the product's `id`
(`productById(id:)`). You can inspect that plan on the catalog-only gateway by adding the `Fusion-Operation-Plan: 1` header.

The issue text for the Hot Chocolate repository is in [ISSUE.md](ISSUE.md).
