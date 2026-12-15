# Fusion: `@defer` fails with "No plan was found for the @defer fragment"

**Product:** Hot Chocolate (Fusion)

**Version:** 16.8.2 (.NET 11, Aspire 17.0.1)

**Link to minimal reproduction:** https://github.com/christiansany/heissischoggi-playground

### Steps to reproduce

1. Clone the repository above (.NET SDK 11 or newer and [Aspire CLI 17.0.1](https://aspire.dev/get-started/install-cli/) required).
2. Run `dotnet run --project src/AppHost` to
   start the gateway and two subgraphs
3. Open the GraphQL IDE of the gateway: http://localhost:5100/graphql
4. Run the operation in `operations/2-defer-name.graphql`. It fails with the error below, while the two other operations succeed.

The AppHost also starts a control gateway with only one of the two subgraphs at http://localhost:5110/graphql, where the same operation works.
It seems the operation planner gets confused when asked to create a plan with defer where all fields come from the same subgraph, when
there are other subgraphs that are also able to resolve some of the type's fields.

### What is expected?

`@defer` should work regardless of where a field is resolved from or how many subgraphs are involved.

### What is actually happening?

Fails with

```
No plan was found for the @defer fragment at path '$.productBySlug'.
   at HotChocolate.Fusion.Planning.OperationPlanner.PlanIncrementalPlan(String operationId, IncrementalPlanDescriptor descriptor, Int32 incrementalPlanId, PlanningBudget budget, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Planning.OperationPlanner.RouteIncrementalPlans(String id, DeferSplitResult splitResult, PlanContextGraph contextGraph, PlanningBudget budget, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Planning.OperationPlanner.CreatePlan(String id, String hash, String shortHash, OperationDefinitionNode operationDefinition, CancellationToken cancellationToken)
   at HotChocolate.Fusion.Execution.Pipeline.OperationPlanMiddleware.PlanOperation(RequestContext context, OperationDocumentInfo operationDocumentInfo, OperationDefinitionNode operation)
   at HotChocolate.Fusion.Execution.Pipeline.OperationPlanMiddleware.InvokeAsync(RequestContext context, RequestDelegate next)
   at HotChocolate.Fusion.Execution.Pipeline.OperationPlanMiddleware.<>c__DisplayClass7_0.<Create>b__1(RequestContext requestContext)
   at HotChocolate.Fusion.Execution.Pipeline.OperationPlanCacheMiddleware.InvokeUncachedAsync(RequestContext context, RequestDelegate next, String operationId)
   at HotChocolate.Execution.Pipeline.DocumentCacheMiddleware.InvokeAndAddToCacheAsync(RequestContext context, OperationDocumentInfo documentInfo)
   at HotChocolate.Fusion.Execution.Pipeline.TimeoutMiddleware.InvokeAsync(RequestContext context)
   at HotChocolate.Execution.Pipeline.ExceptionMiddleware.InvokeAsync(RequestContext context)
```
