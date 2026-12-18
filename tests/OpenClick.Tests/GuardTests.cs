using System;
using OpenClick.Core;
using Xunit;

public class GuardTests
{
    [Fact]
    public void Commands()
    {
        Assert.Equal(GuardAsk.Start, GuardCommand.Parse("Guard my laptop."));
        Assert.Equal(GuardAsk.Start, GuardCommand.Parse("hey click, keep an eye on my laptop while I'm away"));
        Assert.Equal(GuardAsk.StartSilent, GuardCommand.Parse("spy mode"));
        Assert.Equal(GuardAsk.StartSilent, GuardCommand.Parse("silent guard"));
        Assert.Equal(GuardAsk.Stop, GuardCommand.Parse("I'm back"));
        Assert.Equal(GuardAsk.Stop, GuardCommand.Parse("stop guarding"));
        Assert.Null(GuardCommand.Parse("watch a video"));
        Assert.Null(GuardCommand.Parse("how does guard mode work"));
    }

    [Fact]
    public void OneArrivalPerVisitor()
    {
        var presence = new Presence();
        var t = new DateTime(2026, 1, 1);
        Assert.False(presence.Look(true, t));
        Assert.True(presence.Look(true, t.AddSeconds(1)));
        Assert.False(presence.Look(true, t.AddSeconds(2)));
        Assert.False(presence.Look(true, t.AddSeconds(40)));
        Assert.True(presence.Look(true, t.AddSeconds(41)));
    }

    [Fact]
    public void Words()
    {
        Assert.Equal("Welcome back. Nobody came by.", GuardText.Summary(0, 0, 0));
        Assert.Equal("Welcome back. 1 visitor, someone touched the laptop, 2 messages.", GuardText.Summary(1, 3, 2));
        Assert.False(GuardText.IsMessage("No thanks."));
        Assert.True(GuardText.IsMessage("Tell him Ravi called"));
    }
}
