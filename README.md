# Best Face

Best Face makes one group photo from a few shots of the same moment. It looks at every face, keeps the picture where the group looks best, and swaps in any face that is smiling more with eyes open in another shot.

Everything happens on the iPhone or iPad. The app does not use an account, the internet, or a paid service. The pictures you pick are never edited. Saving adds a new photo to your library.

## What you need

- A Mac with Xcode 26.6 or later, from the Mac App Store. This project was built and run with Xcode 27.2. Xcode 26.6 still builds it.
- The iOS Simulator that comes with that Xcode, or an iPhone or iPad with iOS 17 or later.
- To run on your own phone, your Apple ID signed in to Xcode. A free Apple ID is enough. The Simulator does not need an Apple ID.

Xcode 27.2 includes iPhone Duo's hinge tools and an iPhone Duo simulator. You do not need them to build or run this app on an earlier iPhone. See [iPhone, iPad, and a foldable iPhone](#iphone-ipad-and-a-foldable-iphone) below.

## Open the project

1. Install Xcode from the Mac App Store if it is not already installed. Open Xcode once and let it finish installing the extra pieces it asks for. If the Simulator is missing, Xcode offers to download it from Settings, then Components.
2. Double-click `BestFace.xcodeproj` in this folder. Do not open the `BestFaceCore` folder by itself. That folder is only the scoring code.
3. Wait until the spinning icon at the top of Xcode stops.

## Run it in the Simulator

You can try the app without a phone and without choosing a signing team.

1. At the top of Xcode, next to the Best Face name, open the device menu.
2. Choose an iPhone or iPad simulator. Any current iPhone is fine. An iPad shows the wider layout.
3. Press the Run button, the triangle at the top left, or press Command-R.

The Simulator does not have your photo library. To try a blend, add a few pictures to the simulated library: drag them onto the Simulator window, or use Photos inside the Simulator. Then use Choose Photos in the app.

## Run it on your iPhone or iPad

Xcode has to stamp the app with your Apple ID before it can run on a phone. This project is set to automatic signing and does not pick a team for you.

1. In the left sidebar, click the blue Best Face project icon at the top.
2. Under TARGETS, click **Best Face** (not BestFaceTests).
3. Open the **Signing & Capabilities** tab.
4. Check **Automatically manage signing**.
5. Open the **Team** menu and choose your name. If the menu is empty, choose **Add an Account…** and sign in with your Apple ID.
6. If Xcode says the bundle identifier is already in use, change the Bundle Identifier to something only you would use, such as `com.yourname.bestface`.
7. Plug the device in. If it asks you to Trust This Computer, tap Trust and enter the device passcode.
8. At the top of Xcode, open the device menu and choose your iPhone or iPad.
9. Press the Run button, or press Command-R.
10. The first time, the device may say the developer is not trusted. On the device, open Settings, then General, then VPN & Device Management. Tap your Apple ID and tap Trust. Then press Run in Xcode again.

## Use the app

1. Tap **Choose Photos** and pick 2 to 10 pictures of the same people. A burst, or a few frames you shot by hand, works best.
2. Tap **Make the Photo**. The first time can take a little while. The phone is doing all of the work itself.
3. **After** is the blended picture. **Before** is the best single original, with no faces swapped.
4. Tap a face to zoom in on it and see its smile and eye scores in each shot. The thumbnails are cropped to that same face. Pinch to zoom, drag to look around, and hold the photo to compare with the original. Tap another thumbnail to use that version. **Use best faces** puts the automatic choices back. A face marked "Poor match" could not be lined up, so it is left out.
5. Tap **Save**. A new photo is added to your library. The shots you picked stay as they were.

The score is the weaker of the smile and the open eyes. A big smile with shut eyes does not win.

## iPhone, iPad, and a foldable iPhone

This is one app for every iPhone size and for iPad. It does not assume a particular model or a fixed screen size. It reads the space it actually has, including when you rotate or when you drag an iPad split view.

- A phone-sized window puts the picture on top and the faces underneath.
- A wide window, such as an iPad turned sideways, puts the other shots and the face scores beside the picture. A tall window, such as an iPad held upright, stacks them so the picture keeps the full width.
- An open foldable screen uses two panes: the photo on one side, and the face list with each candidate on the other. A compact, nearly square window does this from its size alone. iPhone Duo's inner screen is a little taller than square, so the app also uses two panes when the hinge reports fully open. A partly open hinge still keeps those panes off the fold. An iPad held upright stays stacked, even though the space under the title bar is nearly square, so the photo keeps the full width.
- A short window, such as a phone on its side, keeps the picture large and the faces in a strip underneath.
- A narrow iPad Split View stacks them, the same way a phone does.
- Rotating or resizing keeps the photo, the scores, and the faces you picked.

iPhone Duo can also report the hinge while the phone is partly open, so the picture and the scores stay on opposite sides of the fold. A book-like fold puts them side by side. A laptop-like fold puts the picture above and the scores below. That report comes from SwiftUI's reserved-region tools, which are part of the iOS 27.1 SDK. The iOS 26.5 SDK that ships with Xcode 26.6 does not have them. Xcode 27.2 does, and it includes an iPhone Duo simulator. Fully open, there is no fold gap; the hinge status is what switches the inner screen to two panes. The app uses the whole window it is given. There is no separate "this is a foldable" switch in the app, and it does not guess from a list of device names.

The project still contains that hinge layout. While building, it looks in the SDK for the reserved-region method. With Xcode 26.6 the method is absent, so the app uses the window size and the size class. When you build with Xcode 27.2, the partly-open hinge is used, and only on iOS 27.1 or later.

You can try the phone, iPad, and iPhone Duo shapes in the Simulator from Product, then Destination.

## Run the tests

In Xcode, choose Product, then Test, or press Command-U. Pick a simulator if Xcode asks.

From Terminal, in this folder:

```sh
xcodebuild test -project BestFace.xcodeproj -scheme BestFace -destination 'platform=iOS Simulator,name=iPhone 17'
```

Use the name of a simulator you have if iPhone 17 is not in the list. The tests check how a face is scored, which photo is chosen as the starting picture, that the same person is matched across shots, and that the layout leaves room for a hinge and follows the window size. They do not need your photo library.

## Limits of this version

- While you choose faces, the preview is built at up to 1,600 pixels on the long side so a swap stays quick. Save writes a new JPEG from the original photos, up to 16,000 pixels on the long side.
- The shots should be the same moment, from nearly the same place. A burst or a small handheld series works best. Photos from very different angles will not line up.
- Everyone you want in the finished picture needs to be visible in the photo the app starts from. A face that appears only in another shot is not pasted onto an empty background.
- Very small, covered, or turned-away faces can be missed. At most 12 faces per photo are used. If the detailed face model cannot start, the app uses the smile and blink detector instead and still builds the picture.
- If the light changes a lot between shots, a swapped face can look a little different from the head around it. The edge is feathered to soften that.
- The saved photo is a new JPEG. It does not replace the original, and it does not copy location information.
