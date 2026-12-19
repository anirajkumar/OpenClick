// Draws a Diagram in 3D: drag to turn it any way, scroll to zoom, click a part to read about it.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Media3D;
using System.Windows.Shapes;
using OpenClick.Core;
using MouseEventArgs = System.Windows.Input.MouseEventArgs;

namespace OpenClick;

internal sealed class DiagramWindow(Action<string> say, Action hush, Func<string> backdrop, Action<string> keepBackdrop)
{
    private Window? window;
    private string? file;   // the user's own model, shown instead of drawn shapes

    public void Close()
    {
        window?.Close();
        window = null;
    }

    public void Show(Diagram diagram, bool floating = true, string? model = null)
    {
        file = model;
        // Stay on the screen it was on.
        var area = SystemParameters.WorkArea;
        var centre = window is { IsVisible: true }
            ? new System.Windows.Point(window.Left + window.ActualWidth / 2, window.Top + window.ActualHeight / 2)
            : new System.Windows.Point(area.Left + area.Width / 2, area.Top + area.Height / 2);
        Close();

        var next = new Window
        {
            Title = diagram.Title, FontFamily = new FontFamily("Segoe UI"), Foreground = Brushes.White, Topmost = true,
            Width = floating ? area.Width * 0.65 : Math.Min(800, area.Width), MinWidth = Math.Min(360, area.Width),
            MinHeight = Math.Min(420, area.Height), Height = floating ? area.Height * 0.85 : Math.Min(700, area.Height),
            Background = floating ? Brushes.Transparent : Backdrop(),
        };
        if (floating) { next.WindowStyle = WindowStyle.None; next.AllowsTransparency = true; }
        else Overlay.DarkTitleBar(next);
        next.Left = centre.X - next.Width / 2;
        next.Top = centre.Y - next.Height / 2;
        next.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Escape) next.Close(); };
        next.Closed += (_, _) => hush();
        next.Content = Build(next, diagram, floating);
        window = next;
        next.Show();
        next.Activate();
    }

    private Brush Backdrop()
    {
        var chosen = backdrop();
        if (chosen == "space")
        {
            var sky = new DrawingGroup();
            sky.Children.Add(new GeometryDrawing(new SolidColorBrush(Color.FromRgb(5, 5, 23)), null, new RectangleGeometry(new Rect(0, 0, 1000, 1000))));
            var stars = new GeometryGroup();
            for (var i = 0; i < 220; i++)   // the same stars every time
                stars.Children.Add(new EllipseGeometry(new System.Windows.Point(i * 7919 % 997, i * 104_729 % 991), i % 3 * 0.5 + 0.8, i % 3 * 0.5 + 0.8));
            sky.Children.Add(new GeometryDrawing(new SolidColorBrush(Color.FromArgb(0xB3, 255, 255, 255)), null, stars));
            return new DrawingBrush(sky) { Stretch = Stretch.UniformToFill };
        }
        if (chosen == "sunset")
            return new LinearGradientBrush(new GradientStopCollection { new(Color.FromRgb(41, 26, 89), 0), new(Color.FromRgb(191, 77, 102), 0.55), new(Color.FromRgb(242, 153, 77), 1) }, 90);
        if (chosen != "studio")
            try
            {
                var picture = new System.Windows.Media.Imaging.BitmapImage();
                picture.BeginInit();
                picture.CacheOption = System.Windows.Media.Imaging.BitmapCacheOption.OnLoad;
                picture.DecodePixelWidth = 1600;
                picture.UriSource = new Uri(chosen, UriKind.Absolute);
                picture.EndInit();
                return new ImageBrush(picture) { Stretch = Stretch.UniformToFill };
            }
            catch (Exception) { }   // moved or unreadable: the studio does
        return new RadialGradientBrush(Color.FromRgb(115, 115, 115), Color.FromRgb(20, 20, 20)) { RadiusX = 0.8, RadiusY = 0.8 };
    }

    private Button BackdropButton(Diagram diagram, bool floating)
    {
        var menu = new ContextMenu();
        void Item(string text, Action click)
        {
            var item = new MenuItem { Header = text, Foreground = Brushes.Black };
            item.Click += (_, _) => click();
            menu.Items.Add(item);
        }
        void Use(string name) { keepBackdrop(name); Show(diagram, false, file); }
        Item("None (float on screen)", () => Show(diagram, true, file));
        Item("Studio", () => Use("studio"));
        Item("Space", () => Use("space"));
        Item("Sunset", () => Use("sunset"));
        Item("My picture…", () =>
        {
            var picker = new Microsoft.Win32.OpenFileDialog { Filter = "Pictures|*.jpg;*.jpeg;*.png;*.bmp" };
            if (picker.ShowDialog() == true) Use(picker.FileName);
        });
        menu.Items.Add(new Separator());
        Item("My 3D models folder…", () =>
        {
            try
            {
                System.IO.Directory.CreateDirectory(Settings.ModelsFolder);
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Settings.ModelsFolder) { UseShellExecute = true });
            }
            catch (Exception e) when (e is System.IO.IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception) { }
        });
        Button button = null!;
        button = Pill("Background ▾", true, () => { menu.PlacementTarget = button; menu.IsOpen = true; });
        return button;
    }

    private static Button Pill(string text, bool filled, Action click)
    {
        var button = new Button { Content = text, Margin = new(4, 0, 4, 4), Padding = new(14, 7, 14, 7) };
        if (!filled) button.Background = new SolidColorBrush(Color.FromArgb(0xF0, 0x14, 0x12, 0x21));
        button.Click += (_, _) => click();
        return button;
    }

    private FrameworkElement Build(Window host, Diagram diagram, bool floating)
    {
        var root = new DockPanel { Margin = new(14) };

        var header = new DockPanel();
        var title = Pill("✥  " + diagram.Title, false, () => { });
        title.Content = new TextBlock { Text = "✥  " + diagram.Title, TextWrapping = TextWrapping.NoWrap, TextTrimming = TextTrimming.CharacterEllipsis };
        title.HorizontalAlignment = System.Windows.HorizontalAlignment.Left;
        title.PreviewMouseLeftButtonDown += (_, e) => { host.DragMove(); e.Handled = true; };   // the handle
        var toggle = BackdropButton(diagram, floating);
        var close = Pill("Close", false, host.Close);
        DockPanel.SetDock(close, Dock.Right);
        DockPanel.SetDock(toggle, Dock.Right);
        header.Children.Add(close);
        header.Children.Add(toggle);
        header.Children.Add(title);   // last, so a long title is what gives way
        DockPanel.SetDock(header, Dock.Top);
        root.Children.Add(header);

        // The explanation: the summary, then whichever part is chosen.
        var name = new TextBlock { FontSize = 17, FontWeight = FontWeights.Bold };
        var text = new TextBlock { Margin = new(0, 6, 0, 0) };
        var buttons = new WrapPanel { Margin = new(0, 8, 0, 0) };
        var body = new StackPanel();
        body.Children.Add(name);
        body.Children.Add(text);
        var inside = new StackPanel();
        var scroll = new ScrollViewer { Content = body, MaxHeight = 150, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
        host.SizeChanged += (_, e) => scroll.MaxHeight = Math.Clamp(e.NewSize.Height * 0.22, 40, 150);   // leave room for the model
        inside.Children.Add(scroll);
        inside.Children.Add(buttons);
        var card = new Border
        {
            Child = inside, Padding = new(16), CornerRadius = new(18), MaxWidth = 580, BorderThickness = new(1),
            BorderBrush = (Brush)Application.Current.Resources["Brand"], Background = new SolidColorBrush(Color.FromArgb(0xF0, 0x14, 0x12, 0x21)),
            Visibility = floating ? Visibility.Collapsed : Visibility.Visible,
        };
        DockPanel.SetDock(card, Dock.Bottom);
        root.Children.Add(card);

        var chosen = -1;
        Action<int> focus = _ => { };
        Action<bool> turning = _ => { };
        void Pick(int index, bool aloud = true)
        {
            chosen = index;
            focus(index);
            var part = index < 0 ? null : diagram.Parts[index];
            name.Text = part?.Name ?? "About this";
            text.Text = part == null ? diagram.Summary : part.Explanation + "\n\n" + part.Details;
            buttons.Visibility = part == null ? Visibility.Collapsed : Visibility.Visible;
            card.Visibility = floating && part == null ? Visibility.Collapsed : Visibility.Visible;
            if (part != null && aloud) say(part.Explanation + " " + part.Details);
        }
        var count = diagram.Parts.Count;
        buttons.Children.Add(Pill("◀ Previous", false, () => Pick((chosen + count - 1) % count)));
        buttons.Children.Add(Pill("Next ▶", false, () => Pick((chosen + 1) % count)));
        buttons.Children.Add(Pill("Read aloud", true, () => say(diagram.Parts[chosen].Explanation + " " + diagram.Parts[chosen].Details)));
        buttons.Children.Add(Pill("✕", false, () => { hush(); Pick(-1); }));
        Pick(-1);

        var own = file == null ? null : ModelFile.Load(file);
        if (file != null && own == null) { text.Text = "I couldn't read that model file."; card.Visibility = Visibility.Visible; }
        if (count > 0)   // one for each part; your own model has no other labels
        {
            var chips = new WrapPanel { HorizontalAlignment = System.Windows.HorizontalAlignment.Center };
            for (var i = 0; i < count; i++)
            {
                var index = i;
                chips.Children.Add(Pill(diagram.Parts[i].Name, false, () => Pick(index)));
            }
            DockPanel.SetDock(chips, Dock.Bottom);
            root.Children.Add(chips);
        }
        var (scene, fly, spinIt) = Scene(host, diagram, own, i => Pick(i));
        (focus, turning) = (fly, spinIt);
        root.Children.Add(scene);   // fills what is left
        var spinning = false;
        Button round = null!;
        round = Pill("360° view", false, () =>
        {
            spinning = !spinning;
            round.Content = spinning ? "Stop turning" : "360° view";
            turning(spinning);
        });
        DockPanel.SetDock(round, Dock.Right);
        header.Children.Insert(header.Children.Count - 1, round);   // before the title, which gives way
        return root;
    }

    private static (FrameworkElement, Action<int>, Action<bool>) Scene(Window host, Diagram diagram, List<ModelPiece>? own, Action<int> picked)
    {
        var model = new Model3DGroup();
        var partOf = new Dictionary<GeometryModel3D, int>();
        // With your own file, it is shown instead of the drawn shapes and their labels.
        var drawn = own == null ? diagram.Parts : [];
        var shapes = drawn.SelectMany((part, i) => part.Shapes.Select(shape => (shape, i)))
            .OrderByDescending(s => s.shape.Opacity);   // see-through ones last, or they hide what is inside
        var bounds = 3.0;
        var pieces = new List<(GeometryModel3D Geometry, Brush Colour, Brush Shine, double Opacity)>();
        GeometryModel3D Solid(List<(double X, double Y, double Z)> points, List<int> triangles, Color color, double opacity, Transform3D place)
        {
            var mesh = new MeshGeometry3D
            {
                Positions = new Point3DCollection(points.Select(p => new Point3D(p.X, p.Y, p.Z))),
                TriangleIndices = new Int32Collection(triangles),
            };
            var material = new MaterialGroup();
            var colour = new SolidColorBrush(color) { Opacity = opacity };
            var shine = new SolidColorBrush(Color.FromArgb(0x50, 255, 255, 255));
            material.Children.Add(new DiffuseMaterial(colour));
            material.Children.Add(new SpecularMaterial(shine, 30));
            var geometry = new GeometryModel3D(mesh, material) { BackMaterial = material, Transform = place };
            model.Children.Add(geometry);
            pieces.Add((geometry, colour, shine, opacity));
            return geometry;
        }
        foreach (var (shape, index) in shapes)
        {
            var (points, triangles) = Core.Mesh.Build(shape);
            var place = new Transform3DGroup();
            foreach (var (axis, degrees) in new[] { (new Vector3D(0, 0, 1), shape.Rotation[2]), (new Vector3D(0, 1, 0), shape.Rotation[1]), (new Vector3D(1, 0, 0), shape.Rotation[0]) })
                place.Children.Add(new RotateTransform3D(new AxisAngleRotation3D(axis, degrees)));
            place.Children.Add(new TranslateTransform3D(shape.Position[0], shape.Position[1], shape.Position[2]));
            var geometry = Solid(points, triangles, Hex(shape.Color), shape.Opacity, place);
            partOf[geometry] = index;
            var box = geometry.Bounds;
            bounds = Math.Max(bounds, new[] { -box.X, box.X + box.SizeX, -box.Y, box.Y + box.SizeY }.Max());
        }
        if (own != null)
        {
            foreach (var piece in own) Solid(piece.Points, piece.Triangles, Hex(piece.Color), 1, Transform3D.Identity);
            bounds = 4.5;
        }

        var turn = Matrix3D.Identity;
        turn.Rotate(new System.Windows.Media.Media3D.Quaternion(new Vector3D(0, 1, 0), -18));
        turn.Rotate(new System.Windows.Media.Media3D.Quaternion(new Vector3D(1, 0, 0), 16));
        var spin = new MatrixTransform3D(turn);
        model.Transform = spin;
        var angle = 0.0;            // of the 360° view
        var middleOf = new Vector3D();   // what is in the middle of the view: the whole, or one part
        void Place()
        {
            var m = Matrix3D.Identity;
            m.Translate(-middleOf);
            m.Rotate(new System.Windows.Media.Media3D.Quaternion(new Vector3D(0, 1, 0), angle));
            m.Append(turn);
            spin.Matrix = m;
        }

        const double fieldOfView = 40;
        var distance = bounds * 4.2;
        var camera = new PerspectiveCamera(new Point3D(0, 0, distance), new Vector3D(0, 0, -1), new Vector3D(0, 1, 0), fieldOfView);
        var world = new Model3DGroup();
        // Soft studio lighting: key, fill and rim, so surfaces read as solid.
        world.Children.Add(new AmbientLight(Color.FromRgb(0x58, 0x58, 0x58)));
        world.Children.Add(new DirectionalLight(Color.FromRgb(0xA8, 0xA8, 0xA8), new Vector3D(-0.5, -0.7, -1)));
        world.Children.Add(new DirectionalLight(Color.FromRgb(0x38, 0x38, 0x3C), new Vector3D(0.9, -0.2, -0.5)));
        world.Children.Add(new DirectionalLight(Color.FromRgb(0x50, 0x4C, 0x48), new Vector3D(-0.5, -0.3, 0.8)));
        world.Children.Add(model);
        var view = new Viewport3D { Camera = camera };
        view.Children.Add(new ModelVisual3D { Content = world });

        // Flat name tags beside the object, each joined to its part by a line.
        var tags = new Canvas();
        var lines = new List<Line>();
        var names = new List<Button>();
        for (var i = 0; i < drawn.Count; i++)
        {
            var index = i;
            var line = new Line { Stroke = new SolidColorBrush(Color.FromArgb(0xB0, 255, 255, 255)), StrokeThickness = 1 };
            var tag = Pill(diagram.Parts[i].Name, false, () => picked(index));
            lines.Add(line);
            names.Add(tag);
            tags.Children.Add(line);
            tags.Children.Add(tag);
        }

        var holder = new Grid { Margin = new(0, 8, 0, 8), ClipToBounds = true };
        holder.Children.Add(view);
        holder.Children.Add(tags);

        void Layout()
        {
            double width = holder.ActualWidth, height = holder.ActualHeight;
            if (width <= 0 || height <= 0) return;
            var lens = width / 2 / Math.Tan(fieldOfView * Math.PI / 360);
            var rows = (drawn.Count + 1) / 2;
            for (var i = 0; i < drawn.Count; i++)
            {
                var all = diagram.Parts[i].Shapes;
                var middle = turn.Transform(new Point3D(all.Average(s => s.Centre[0]), all.Average(s => s.Centre[1]), all.Average(s => s.Centre[2])));
                names[i].Measure(new System.Windows.Size(double.PositiveInfinity, double.PositiveInfinity));
                var size = names[i].DesiredSize;
                var left = i % 2 == 0 ? Math.Max(0, width - size.Width) : 0;
                var top = (i / 2 + 0.5) * height / rows - size.Height / 2;
                Canvas.SetLeft(names[i], left);
                Canvas.SetTop(names[i], top);
                lines[i].X1 = width / 2 + middle.X / (distance - middle.Z) * lens;
                lines[i].Y1 = height / 2 - middle.Y / (distance - middle.Z) * lens;
                lines[i].X2 = i % 2 == 0 ? left : size.Width;   // stops at the tag's near edge
                lines[i].Y2 = top + size.Height / 2;
            }
        }
        // Flying to a part and turning all the way round share one clock, which runs only while needed.
        var focused = -1;
        var spinning = false;
        Vector3D goal = default;
        var far = distance;
        var flying = 0;   // frames left
        var clock = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(30) };
        clock.Tick += (_, _) =>
        {
            if (flying > 0)
            {
                flying--;
                middleOf += (goal - middleOf) / (flying / 4.0 + 1);
                distance += (far - distance) / (flying / 4.0 + 1);
                camera.Position = new Point3D(0, 0, distance);
            }
            if (spinning) angle = (angle + 360 * 0.03 / 14) % 360;
            else if (angle != 0)   // back the short way
            {
                var back = angle > 180 ? angle - 360 : angle;
                angle = Math.Abs(back) < 1 ? 0 : (back * 0.8 + 360) % 360;
            }
            Place();
            var plain = focused < 0 && !spinning && angle == 0;   // names would swim or block the close-up
            tags.Visibility = plain ? Visibility.Visible : Visibility.Collapsed;
            if (plain) Layout();
            if (flying == 0 && !spinning && angle == 0) clock.Stop();
        };
        host.Closed += (_, _) => clock.Stop();
        void Focus(int index)
        {
            var box = Rect3D.Empty;
            foreach (var piece in pieces)
                if (partOf.TryGetValue(piece.Geometry, out var of) && of == index)
                    box.Union(piece.Geometry.Bounds);
            var found = index >= 0 && !box.IsEmpty;   // your own file has no parts to fly to
            if (!found && focused < 0) return;
            focused = found ? index : -1;
            var radius = found ? Math.Max(new Vector3D(box.SizeX, box.SizeY, box.SizeZ).Length / 2, bounds * 0.12) : 0;
            goal = found ? new Vector3D(box.X + box.SizeX / 2, box.Y + box.SizeY / 2, box.Z + box.SizeZ / 2) : default;
            far = found ? Math.Min(bounds * 4.2, radius / Math.Sin(fieldOfView * Math.PI / 360) * 1.6) : bounds * 4.2;
            flying = 30;
            // The chosen part is drawn first, or the faded ones in front would hide it.
            model.Children.Clear();
            foreach (var piece in pieces.OrderByDescending(p => found && partOf.TryGetValue(p.Geometry, out var of) && of == focused))
            {
                var faded = found && !(partOf.TryGetValue(piece.Geometry, out var of) && of == focused);
                piece.Colour.Opacity = piece.Opacity * (faded ? 0.15 : 1);
                piece.Shine.Opacity = faded ? 0.15 : 1;
                model.Children.Add(piece.Geometry);
            }
            tags.Visibility = Visibility.Collapsed;
            clock.Start();
        }
        void Spin(bool on)
        {
            spinning = on;
            tags.Visibility = Visibility.Collapsed;
            clock.Start();
        }

        holder.SizeChanged += (_, _) => Layout();
        holder.Loaded += (_, _) => Layout();

        if (host.Background != Brushes.Transparent) holder.Background = Brushes.Transparent;
        System.Windows.Point from = default, pressed = default;
        holder.MouseLeftButtonDown += (_, e) =>
        {
            if ((Keyboard.Modifiers & ModifierKeys.Alt) != 0) { host.DragMove(); return; }
            from = pressed = e.GetPosition(view);
            holder.CaptureMouse();
        };
        holder.MouseMove += (_, e) =>
        {
            if (!holder.IsMouseCaptured) return;
            var now = e.GetPosition(view);
            turn.Rotate(new System.Windows.Media.Media3D.Quaternion(new Vector3D(0, 1, 0), (now.X - from.X) * 0.5));
            turn.Rotate(new System.Windows.Media.Media3D.Quaternion(new Vector3D(1, 0, 0), (now.Y - from.Y) * 0.5));
            Place();
            from = now;
            Layout();
        };
        holder.MouseLeftButtonUp += (_, e) =>
        {
            if (!holder.IsMouseCaptured) return;
            holder.ReleaseMouseCapture();
            var now = e.GetPosition(view);
            if ((now - pressed).Length < 4 && VisualTreeHelper.HitTest(view, now) is RayMeshGeometry3DHitTestResult { ModelHit: GeometryModel3D hit }
                && partOf.TryGetValue(hit, out var index)) picked(index);
        };
        holder.MouseWheel += (_, e) =>
        {
            distance = Math.Clamp(distance * (e.Delta > 0 ? 0.9 : 1.1), bounds * (focused < 0 ? 2 : 0.5), bounds * 10);
            flying = 0;
            camera.Position = new Point3D(0, 0, distance);
            Layout();
        };
        return (holder, Focus, Spin);
    }

    private static Color Hex(string hex) =>
        hex.Length == 7 && hex[0] == '#' && int.TryParse(hex.AsSpan(1), System.Globalization.NumberStyles.HexNumber, null, out var v)
            ? Color.FromRgb((byte)(v >> 16), (byte)(v >> 8), (byte)v)
            : Colors.Gray;
}
