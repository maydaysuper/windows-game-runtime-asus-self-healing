namespace WindowsGameRuntimeASUSSelfHealing.WinUI.Models;

public sealed record BrokerExecutionResult(
    bool Success,
    string Detail,
    string State,
    string TransactionId)
{
    public string UserTitle => BrokerUserCopy.Title(Success, State);
}

public static class BrokerUserCopy
{
    public static string Title(bool success, string? state)
    {
        if (success) return "修复已返回";
        return state switch
        {
            "UAC_CANCELLED" => "系统确认被拒绝",
            "BROKER_START_FAILED" or "PREPARE_FAILED" => "Broker 没拉起",
            "BROKER_STILL_RUNNING" or "BROKER_NO_RESPONSE" or "BROKER_WAIT_CANCELLED" => "修复超时",
            _ => "修复未完成"
        };
    }
}
