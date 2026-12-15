<!-- Title: Fusion: "No plan was found for the @defer fragment" when the deferred fields and the parent field come from the same single subgraph -->

**Product:** Hot Chocolate (Fusion)

**Version:** 16.7.7 (also 16.8.0-p.25)

**Link to minimal reproduction:** https://github.com/christiansany/heissischoggi-playground

### Steps to reproduce

1. Clone the repository above (.NET SDK 10 or newer).
2. Run `dotnet run --project src/AppHost` (or `dotnet run --project src/AppHost -p:HotChocolateVersion=16.8.0-p.25`). Aspire starts the subgraphs, fetches their live schemas, composes the gateways and starts them. No manual schema export or Nitro CLI step is needed.
3. Open the GraphQL IDE of the gateway: http://localhost:5100/graphql
4. Run the operation in `operations/2-slug-defer-name.graphql`. It fails with the error below.

The AppHost also starts a Catalog-only control gateway at http://localhost:5110/graphql, where the same operation works.

With the AppHost running, `./scripts/repro.sh` sends all operations to both gateways and writes `results/<version>/REPORT.md` (requires Bash, `jq`, `curl` and `unzip`). Set `HC_VERSION` to match the running AppHost when capturing a different version.

Two source schemas (shortened):

```graphql
# catalog
type Query {
  productById(id: Int!): Product @shareable @lookup
  productBySlug(slug: String!): Product
}
type Product @key(fields: "id") {
  id: Int!
  name: String!
}

# reviews
type Query {
  productById(id: Int!): Product @shareable @lookup
}
type Product @key(fields: "id") {
  id: Int!
  rating: Float!
}
```

Operation sent to the gateway:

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

### What is expected?

The operation is planned and the deferred part is delivered incrementally:
an initial step `productBySlug { id }` in `catalog`, then a deferred step `productById(id:) { name }` in `catalog`.

That is the plan the gateway produces for the same operation when only `catalog` is composed.

### What is actually happening?

Planning fails with `No plan was found for the @defer fragment at path '$.productBySlug'`.

In the repro the failing case has these properties:

- the parent field (`productBySlug`) is served by one subgraph only,
- every deferred field is served by that same subgraph,
- a second subgraph also contributes to the type.

| Operation | `catalog` only | `catalog` + `reviews` |
|---|---|---|
| `productBySlug { id name }` | ok | ok |
| `productBySlug { id ... @defer { name } }` | ok, deferred | **No plan was found** |
| `productBySlug { id ... @defer { name rating } }` | n/a (no `rating`) | ok, deferred |
| `productBySlug { id ... @defer { rating } }` | n/a (no `rating`) | ok, deferred |
| `productById(id: 1) { id ... @defer { name } }` | ok, deferred | ok, deferred |

### Relevant log output

The response is HTTP 200 with the error `Unexpected Execution Error`; this is its `extensions.exception`:

```
No plan was found for the @defer fragment at path '$.productBySlug'.
   at HotChocolate.Fusion.Planning.OperationPlanner.PlanIncrementalPlan(String operationId, IncrementalPlanDescriptor descriptor, Int32 incrementalPlanId, PlanningBudget budget, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Planning.OperationPlanner.RouteIncrementalPlans(String id, DeferSplitResult splitResult, PlanContextGraph contextGraph, PlanningBudget budget, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Planning.OperationPlanner.CreatePlan(String id, String hash, String shortHash, OperationDefinitionNode operationDefinition, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Execution.Pipeline.OperationPlanMiddleware.PlanOperation(RequestContext context, OperationDocumentInfo operationDocumentInfo, OperationDefinitionNode operation)
   ... (6 more frames, see results/16.7.7/catalog+reviews/2-slug-defer-name.response.txt)
```

### Additional context

- Results for every operation and composition, with the operation plans (JSON) of all operations that could be planned: `results/16.7.7/REPORT.md` in the repro.
- The plan of the working `... @defer { name rating }` operation contains the kind of step the failing operation needs: a deferred `productById(id:) { name }` in `catalog`.
- The committed results predate the Aspire migration and used Nitro CLI 16.7.7 for composition. The AppHost now uses `HotChocolate.Fusion.Aspire` with the same package version as the services.
- Found on a production gateway on 16.7.6.
- Not root-caused.
