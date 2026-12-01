using WindowsGameRuntimeASUSSelfHealing.WinUI.Models;
using WindowsGameRuntimeASUSSelfHealing.WinUI.Services;
using WindowsGameRuntimeASUSSelfHealing.WinUI.Services.Contracts;
using Xunit;

namespace WGR.Tests;

public sealed class RepairWorkflowTests
{
    [Fact]
    public async Task Launch_eligible_4151_with_hal_not_eligible_records_Eligible_and_allows_broker()
    {
        var wf = NewWorkflow();
        await wf.RecordPlanAsync("ASUS", "", "NO_ACTION_REQUIRED", eligible: false, "4151", launchEligible: true);

        Assert.Equal(RepairWorkflowPhase.Eligible, wf.Current.Phase);
        Assert.Equal("ELIGIBLE", wf.Current.State);
        Assert.True(wf.Current.Eligible);

        await wf.RecordBrokerStartAsync("ASUS_CRATE", "");
        Assert.Equal(RepairWorkflowPhase.BrokerRunning, wf.Current.Phase);
    }

    [Fact]
    public async Task Auto_repair_from_Idle_after_page_load_can_start_broker()
    {
        var wf = NewWorkflow();
        Assert.Equal(RepairWorkflowPhase.Idle, wf.Current.Phase);

        var ex = await Record.ExceptionAsync(() => wf.RecordBrokerStartAsync("ASUS_CRATE", ""));
        Assert.Null(ex);
        Assert.Equal(RepairWorkflowPhase.BrokerRunning, wf.Current.Phase);
    }

    [Fact]
    public async Task Planned_to_BrokerRunning_no_longer_throws()
    {
        var wf = NewWorkflow();
        await wf.RecordPlanAsync("ASUS", "", "NO_ACTION_REQUIRED", eligible: false, "不必修复");
        Assert.Equal(RepairWorkflowPhase.Planned, wf.Current.Phase);

        var ex = await Record.ExceptionAsync(() => wf.RecordBrokerStartAsync("ASUS_CRATE", ""));
        Assert.Null(ex);
        Assert.Equal(RepairWorkflowPhase.BrokerRunning, wf.Current.Phase);
    }

    [Fact]
    public async Task Verified_to_BrokerRunning_still_blocked_with_plain_chinese()
    {
        var wf = NewWorkflow();
        await wf.RecordPlanAsync("ASUS", "", "ELIGIBLE", eligible: true, "ok");
        await wf.RecordBrokerStartAsync("ASUS_CRATE", "");
        await wf.RecordBrokerResultAsync("ASUS_CRATE", "", true, "COMPLETED", "done");
        Assert.Equal(RepairWorkflowPhase.Verified, wf.Current.Phase);

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() => wf.RecordBrokerStartAsync("ASUS_CRATE", ""));
        Assert.Equal(RepairWorkflowRules.IllegalTransitionMessage(RepairWorkflowPhase.Verified, RepairWorkflowPhase.BrokerRunning), ex.Message);
        Assert.DoesNotContain("->", ex.Message, StringComparison.Ordinal);
        Assert.DoesNotContain("Planned", ex.Message, StringComparison.Ordinal);
        Assert.DoesNotContain("BrokerRunning", ex.Message, StringComparison.Ordinal);
        Assert.DoesNotContain("非法修复流程跳转", ex.Message, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData(false, true, "NO_ACTION_REQUIRED", RepairWorkflowPhase.Eligible, "ELIGIBLE")]
    [InlineData(true, false, "NO_ACTION_REQUIRED", RepairWorkflowPhase.Eligible, "ELIGIBLE")]
    [InlineData(false, false, "NO_ACTION_REQUIRED", RepairWorkflowPhase.Planned, "NO_ACTION_REQUIRED")]
    [InlineData(false, false, "DIAGNOSE_ONLY", RepairWorkflowPhase.Blocked, "DIAGNOSE_ONLY")]
    public void PhaseForPlan_matches_expected(bool eligible, bool launchEligible, string planState, RepairWorkflowPhase phase, string recorded)
    {
        Assert.Equal(phase, RepairWorkflowRules.PhaseForPlan(eligible, launchEligible, planState));
        Assert.Equal(recorded, RepairWorkflowRules.PlanStateForRecord(eligible || launchEligible, planState));
        Assert.True(RepairWorkflowRules.CanTransition(RepairWorkflowPhase.Idle, RepairWorkflowPhase.BrokerRunning));
        Assert.True(RepairWorkflowRules.CanTransition(RepairWorkflowPhase.Planned, RepairWorkflowPhase.BrokerRunning));
        Assert.True(RepairWorkflowRules.CanTransition(RepairWorkflowPhase.Diagnosed, RepairWorkflowPhase.BrokerRunning));
        Assert.False(RepairWorkflowRules.CanTransition(RepairWorkflowPhase.Verified, RepairWorkflowPhase.BrokerRunning));
    }

    private static RepairWorkflowCoordinator NewWorkflow()
        => new(new MemoryWorkflowStore());

    private sealed class MemoryWorkflowStore : IStateStore
    {
        public RepairWorkflowSnapshot? Workflow { get; set; }
        public string DatabasePath => "";
        public Task InitializeAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task RecordWorkflowAsync(RepairWorkflowSnapshot snapshot, CancellationToken cancellationToken = default)
        {
            Workflow = snapshot;
            return Task.CompletedTask;
        }
        public Task<RepairWorkflowSnapshot?> GetWorkflowAsync(CancellationToken cancellationToken = default)
            => Task.FromResult(Workflow);
        public Task<DateTimeOffset?> GetEventCursorAsync(string stream, CancellationToken cancellationToken = default) => Task.FromResult<DateTimeOffset?>(null);
        public Task SetEventCursorAsync(string stream, DateTimeOffset cursorUtc, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task RecordEventSyncAsync(string stream, DateTimeOffset attemptedUtc, bool success, int newEventCount, string error = "", CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task<int> UpsertCrashEventsAsync(IEnumerable<CrashEventRecord> events, CancellationToken cancellationToken = default) => Task.FromResult(0);
        public Task<IReadOnlyList<CrashEventItem>> ReadCrashEventGroupsAsync(int days = 7, int maxEvents = 120, CancellationToken cancellationToken = default) => Task.FromResult((IReadOnlyList<CrashEventItem>)Array.Empty<CrashEventItem>());
        public Task SaveDumpAnalysisAsync(DumpAnalysisResult result, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task<IReadOnlyList<DumpAnalysisResult>> ReadDumpAnalysesAsync(int maxItems = 30, CancellationToken cancellationToken = default) => Task.FromResult((IReadOnlyList<DumpAnalysisResult>)Array.Empty<DumpAnalysisResult>());
        public Task UpsertComponentStatesAsync(IEnumerable<ComponentItem> items, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task<IReadOnlyList<ComponentItem>> ReadComponentStatesAsync(string group = "", CancellationToken cancellationToken = default) => Task.FromResult((IReadOnlyList<ComponentItem>)Array.Empty<ComponentItem>());
        public Task UpsertTransactionsAsync(IEnumerable<TransactionItem> items, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task<IReadOnlyList<TransactionItem>> ReadTransactionsAsync(int maxTransactions = 50, CancellationToken cancellationToken = default) => Task.FromResult((IReadOnlyList<TransactionItem>)Array.Empty<TransactionItem>());
        public Task UpsertIncidentsAsync(IEnumerable<System.Text.Json.JsonElement> incidents, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task<StateStoreStatus> GetStatusAsync(CancellationToken cancellationToken = default) => Task.FromResult(new StateStoreStatus("", 0, 0, 0, 0, 0, 0, "", 0, null, "", ""));
        public Task PruneAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task ClearVolatileCacheAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;
    }
}
