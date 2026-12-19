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
        foreach (var said in new[] { "Hey Click, I'm back", "hey clicky I am back", "I'm back now", "I'm back, thanks", "I have returned", "stand down", "end the watchman role" })
            Assert.Equal(GuardAsk.Stop, GuardCommand.Parse(said));
        foreach (var said in GuardText.Returns) Assert.Equal(GuardAsk.Stop, GuardCommand.Parse(said));
        Assert.Null(GuardCommand.Parse("I'm back at five"));
        foreach (var said in new[] { "I'm stepping out for a while just keep an eye on my laptop", "Click keep an eye on my laptop while I am stepping away for a while",
                     "I am going for lunch, so please watch my laptop until I get back",
                     "What's my laptop while I'm going away now",
                     "Watch my laptop I'm I'm going away", "Watch my laptop I will be back",
                     "guide my laptop", "God my laptop", "card my PC", "Got my laptop" })
            Assert.Equal(GuardAsk.Start, GuardCommand.Parse(said));
        foreach (var said in new[] { "it's me I'm back", "Fake click I'm back", "hey quick I am back" }) Assert.True(GuardCommand.IsReturn(said), said);
        Assert.False(GuardCommand.IsReturn("ask him to call me back"));
        Assert.False(GuardCommand.IsReturn("I will be back at five"));
        Assert.False(GuardCommand.IsReturn("please tell him the parcel is here and I am back on Monday morning"));
        Assert.Null(GuardCommand.Parse("I need to protect my laptop"));
        Assert.Null(GuardCommand.Parse("got my laptop back from repair"));
        Assert.Null(GuardCommand.Parse("how do I protect my laptop when I'm away"));
        Assert.Null(GuardCommand.Parse("don't watch my laptop when I step out"));
        Assert.Null(GuardCommand.Parse("watch my computer usage"));
        Assert.Null(GuardCommand.Parse("what's my laptop model"));
        Assert.Null(GuardCommand.Parse("So while I was away you were keeping an eye on my laptop"));
        Assert.Null(GuardCommand.Parse("how do I guard my laptop from viruses"));
        Assert.Contains("guard my laptop", Protocol.SystemPrompt);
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
    public void AlertsGoToOneAddressOnly()
    {
        Assert.Equal("a@example.com", GuardText.Address(" a@example.com "));
        foreach (var bad in new[] { "", "a@example", "a@example.com; b@example.com", "A <a@example.com>", "+91 98765 43210" })
            Assert.Null(GuardText.Address(bad));
    }

    [Fact]
    public void Words()
    {
        Assert.Equal("Welcome back. Nobody came by.", GuardText.Summary(0, 0, 0));
        Assert.Equal("Welcome back. 2 visitors. I sent 1 alert by email.", GuardText.Summary(2, 0, 0, sent: 1));
        Assert.Equal("Welcome back. 1 visitor. 2 alerts could not be sent.", GuardText.Summary(1, 0, 0, sent: 1, failed: 2));
        Assert.Equal("Niraj", GuardText.FirstName("A. Niraj Kumar"));
        Assert.Equal("", GuardText.FirstName("A K"));
        Assert.Equal("Welcome back. 1 visitor, someone touched the laptop, 2 messages.", GuardText.Summary(1, 3, 2));
        Assert.False(GuardText.IsMessage("No thanks."));
        Assert.True(GuardText.IsMessage("Tell him Ravi called"));
    }
}
