using WindowsGameRuntimeASUSSelfHealing.WinUI.Models;
using Xunit;

namespace WGR.Tests;

public sealed class BrokerUserCopyTests
{
    [Theory]
    [InlineData(true, "COMPLETED", "修复已返回")]
    [InlineData(false, "UAC_CANCELLED", "系统确认被拒绝")]
    [InlineData(false, "BROKER_START_FAILED", "Broker 没拉起")]
    [InlineData(false, "PREPARE_FAILED", "Broker 没拉起")]
    [InlineData(false, "BROKER_STILL_RUNNING", "修复超时")]
    [InlineData(false, "BROKER_NO_RESPONSE", "修复超时")]
    [InlineData(false, "BROKER_WAIT_CANCELLED", "修复超时")]
    [InlineData(false, "FAILED", "修复未完成")]
    public void Title_matches_broker_state(bool success, string state, string expected)
    {
        Assert.Equal(expected, BrokerUserCopy.Title(success, state));
        Assert.Equal(expected, new BrokerExecutionResult(success, "detail", state, "").UserTitle);
    }
}
