// Clicky in 3D, after the Mac's MascotScript: the same shape and moods, built from WPF meshes (no glove gestures).
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Media3D;
using System.Windows.Threading;

namespace OpenClick;

internal sealed class Mascot3D : UserControl
{
    private readonly DispatcherTimer clock = new() { Interval = TimeSpan.FromMilliseconds(33) };
    private readonly AxisAngleRotation3D turn = new(new(0, 1, 0), 0), tilt = new(new(1, 0, 0), 0);
    private readonly TranslateTransform3D lift = new();
    private readonly ScaleTransform3D lids = new(1, 1, 1, 0, .06, 0);
    private readonly GeometryModel3D mouth;
    private double smiling = 1;

    public string Mood { get; set; } = "idle";

    public Mascot3D()
    {
        var body = new Model3DGroup();
        body.Children.Add(Part(Ball(.78, .72, .74, new()), Color.FromRgb(0xF7, 0x80, 0x38)));
        var leaf = Part(Ball(.27, .09, .16, new()), Color.FromRgb(0x59, 0xB8, 0x40));
        leaf.Transform = new Transform3DGroup { Children = { new RotateTransform3D(new AxisAngleRotation3D(new(0, 0, 1), -29)), new TranslateTransform3D(-.22, .76, .02) } };
        body.Children.Add(leaf);
        body.Children.Add(Part(Arrow(), Colors.White));
        var eyes = new Model3DGroup { Transform = lids };
        foreach (var side in new[] { -1, 1 })
        {
            eyes.Children.Add(Part(Ball(.155, .19, .13, new(.27 * side, .06, .63)), Colors.White));
            eyes.Children.Add(Part(Ball(.075, .085, .05, new(.25 * side, .05, .75)), Color.FromRgb(0x21, 0x17, 0x14)));
            body.Children.Add(Part(Ball(.09, .07, .03, new(.45 * side, -.17, Front(.45, -.17) - .01)), Color.FromRgb(0xFF, 0x8C, 0x80)));
        }
        body.Children.Add(eyes);
        mouth = Part(Mouth(1), Color.FromRgb(0x29, 0x1A, 0x14));
        body.Children.Add(mouth);
        body.Transform = new Transform3DGroup { Children = { new RotateTransform3D(turn), new RotateTransform3D(tilt), lift } };

        var scene = new Model3DGroup();
        scene.Children.Add(new AmbientLight(Color.FromRgb(0x8C, 0x8C, 0x8C)));
        scene.Children.Add(new DirectionalLight(Color.FromRgb(0x99, 0x99, 0x99), new Vector3D(.5, -.8, -.7)));
        scene.Children.Add(body);
        var view = new Viewport3D { Camera = new PerspectiveCamera(new(0, .2, 4.6), new(0, 0, -1), new(0, 1, 0), 36) };
        view.Children.Add(new ModelVisual3D { Content = scene });
        Content = view;
        Background = Brushes.Transparent;

        clock.Tick += (_, _) => Step();
        IsVisibleChanged += (_, _) => clock.IsEnabled = IsVisible;
        // A minimised window is "visible" to WPF but nobody sees it: it cost a third of a core when it kept animating.
        Loaded += (_, _) =>
        {
            if (Window.GetWindow(this) is not { } w) return;
            w.StateChanged += (_, _) => clock.IsEnabled = IsVisible && w.WindowState != WindowState.Minimized;
        };
    }

    private void Step()
    {
        var t = Environment.TickCount64 / 1000.0;
        var (x, y) = Look();
        var working = Mood == "working";
        turn.Angle = (Math.Sin(t * (working ? 3 : .8)) * (working ? .25 : .12) + x * .35) * 57.3;
        tilt.Angle = -y * .22 * 57.3;
        lift.OffsetY = working ? Math.Sin(t * 6) * .05 : Mood == "sad" ? -.05 : Math.Sin(t * 2) * .025;
        var blink = t % 3.5 < .14 ? .1 : 1;
        lids.ScaleY = Mood == "listening" ? blink * 1.12 : Mood == "sad" ? blink * .7 : blink;
        var smile = Mood switch { "happy" => 1.5, "sad" => -1.2, "working" => .2, "listening" => .7, _ => 1.0 };
        if (smile != smiling) mouth.Geometry = Mouth(smiling = smile);
    }

    /// Where the pointer is, from the mascot, -1 to 1 each way.
    private (double, double) Look()
    {
        if (PresentationSource.FromVisual(this) == null || ActualWidth == 0) return (0, 0);
        var centre = PointToScreen(new Point(ActualWidth / 2, ActualHeight / 2));
        var pointer = System.Windows.Forms.Cursor.Position;
        return (Math.Clamp((pointer.X - centre.X) / 500, -1, 1), Math.Clamp((centre.Y - pointer.Y) / 500, -1, 1));
    }

    /// The front of the body at this point.
    private static double Front(double x, double y) => .74 * Math.Sqrt(Math.Max(0, 1 - x * x / (.78 * .78) - y * y / (.72 * .72)));

    private static MeshGeometry3D Mouth(double smile)
    {
        var all = new MeshGeometry3D();
        for (var x = -.17; x <= .171; x += .02)
        {
            var y = -.25 + (x * x - .015) * 2.4 * smile;
            var dot = Ball(.028, .028, .02, new(x, y, Front(x, y)), 6);
            var first = all.Positions.Count;
            foreach (var p in dot.Positions) all.Positions.Add(p);
            foreach (var n in dot.Normals) all.Normals.Add(n);
            foreach (var i in dot.TriangleIndices) all.TriangleIndices.Add(first + i);
        }
        return all;
    }

    private static GeometryModel3D Part(MeshGeometry3D mesh, Color colour)
    {
        var material = new MaterialGroup();
        material.Children.Add(new DiffuseMaterial(new SolidColorBrush(colour)));
        material.Children.Add(new SpecularMaterial(new SolidColorBrush(Color.FromRgb(0x50, 0x40, 0x38)), 24));
        return new GeometryModel3D(mesh, material);
    }

    private static MeshGeometry3D Ball(double rx, double ry, double rz, Point3D centre, int steps = 28)
    {
        var mesh = new MeshGeometry3D();
        for (var lat = 0; lat <= steps; lat++)
            for (var lon = 0; lon <= steps; lon++)
            {
                double a = Math.PI * lat / steps - Math.PI / 2, b = 2 * Math.PI * lon / steps;
                double x = Math.Cos(a) * Math.Sin(b), y = Math.Sin(a), z = Math.Cos(a) * Math.Cos(b);
                mesh.Positions.Add(new(centre.X + x * rx, centre.Y + y * ry, centre.Z + z * rz));
                mesh.Normals.Add(new(x / rx, y / ry, z / rz));
            }
        for (var lat = 0; lat < steps; lat++)
            for (var lon = 0; lon < steps; lon++)
            {
                var i = lat * (steps + 1) + lon;
                foreach (var corner in new[] { i, i + 1, i + steps + 2, i, i + steps + 2, i + steps + 1 }) mesh.TriangleIndices.Add(corner);
            }
        return mesh;
    }

    /// The cursor-arrow antenna: the Mac's outline, with a little thickness.
    private static MeshGeometry3D Arrow()
    {
        Point[] outline = [new(0, .42), new(0, 0), new(.09, .09), new(.16, -.07), new(.23, -.03), new(.16, .13), new(.29, .14)];
        int[] face = [0, 1, 2, 0, 2, 5, 0, 5, 6, 2, 3, 4, 2, 4, 5];
        var mesh = new MeshGeometry3D();
        Point3D At(int i, double z) => new(outline[i].X + .06, outline[i].Y + .8, z);
        void Triangle(Point3D a, Point3D b, Point3D c)
        {
            foreach (var p in new[] { a, b, c }) { mesh.TriangleIndices.Add(mesh.Positions.Count); mesh.Positions.Add(p); }
        }
        for (var i = 0; i < face.Length; i += 3)
        {
            Triangle(At(face[i], .05), At(face[i + 1], .05), At(face[i + 2], .05));
            Triangle(At(face[i], -.05), At(face[i + 2], -.05), At(face[i + 1], -.05));
        }
        for (var i = 0; i < outline.Length; i++)
        {
            var j = (i + 1) % outline.Length;
            Triangle(At(i, .05), At(i, -.05), At(j, -.05));
            Triangle(At(i, .05), At(j, -.05), At(j, .05));
        }
        return mesh;
    }
}
